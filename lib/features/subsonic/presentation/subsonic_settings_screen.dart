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
import '../../../core/widgets/origo_chrome.dart';
import '../../../core/widgets/auto_text_input.dart';
import '../../../core/widgets/fx_icon_button.dart';
import '../../../core/widgets/fx_switch.dart';
import '../../../core/widgets/koyze_modal.dart';
import '../../../core/widgets/root_shell_layout.dart';
import '../../../core/widgets/tv_focusable.dart';
import '../../nas/domain/nas_client.dart';
import '../../nas/domain/nas_config.dart';
import '../../nas/domain/nas_kind.dart';
import '../../nas/domain/webdav_client.dart';
import '../../nas/presentation/plex_pin_dialog.dart';
import '../../nas/presentation/webdav_directory_picker.dart';
import '../../nas/domain/nas_url.dart';
import '../../nas/domain/self_hosted_kind.dart';
import '../../nas/presentation/nas_provider.dart';
import '../domain/subsonic_config.dart';
import '../domain/subsonic_url.dart';
import 'subsonic_provider.dart';
import '../../../core/widgets/loading_widget.dart';

import 'package:koyze/core/widgets/koyze_icon.dart';
class SubsonicSettingsScreen extends ConsumerStatefulWidget {
  const SubsonicSettingsScreen({super.key, this.initialKind});

  final SelfHostedKind? initialKind;

  @override
  ConsumerState<SubsonicSettingsScreen> createState() =>
      _SubsonicSettingsScreenState();
}

class _SubsonicSettingsScreenState
    extends ConsumerState<SubsonicSettingsScreen> {
  final _urlController = TextEditingController();
  final _usernameController = TextEditingController();
  final _passwordController = TextEditingController();
  final _rootPathController = TextEditingController();
  final _urlFocus = FocusNode();
  bool _legacyAuth = false;
  bool _obscurePassword = true;
  bool _busy = false;
  bool _hydrated = false;
  SelfHostedKind? _hydratedKind;
  SelfHostedKind? _seededKind;
  NasAuthMethod _webDavAuth = NasAuthMethod.basic;
  String? _plexClientId;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _seedInitialKind();
    });
  }

  @override
  void dispose() {
    _urlController.dispose();
    _usernameController.dispose();
    _passwordController.dispose();
    _rootPathController.dispose();
    _urlFocus.dispose();
    super.dispose();
  }

  SelfHostedKind get _kind => ref.read(selfHostedKindProvider);

  bool get _isWebDav => _kind == SelfHostedKind.webdav;

  /// WebDAV 与群晖只吐静态文件，压码率这档对它们没有意义。
  bool get _supportsTranscoding {
    final nasKind = _kind.nasKind;
    if (nasKind == null) return true;
    return nasKind != NasKind.webdav && nasKind != NasKind.audiostation;
  }

  String _qualityLabel(BuildContext context, String quality) {
    if (quality == kNasQualityOriginal) return S.of(context).qualityOriginal;
    final kbps = quality.replaceAll('k', '');
    return '$kbps kbps';
  }

  Future<void> _setQuality(String quality) async {
    final nasKind = _kind.nasKind;
    try {
      if (nasKind == null) {
        await setSubsonicStreamQuality(ref, quality);
      } else {
        await setNasStreamQuality(ref, nasKind, quality);
      }
    } catch (error) {
      if (!mounted) return;
      showAppNotification('$error', type: AppNotificationType.error);
    }
  }

  void _selectKind(SelfHostedKind kind) {
    if (kind == _kind) return;
    setState(() {
      _hydrated = false;
      _passwordController.clear();
    });
    ref.read(selfHostedKindProvider.notifier).select(kind);
  }

  void _seedInitialKind() {
    final initial = widget.initialKind;
    if (initial == null || _seededKind == initial) return;
    _seededKind = initial;
    if (ref.read(selfHostedKindProvider) == initial) return;
    ref.read(selfHostedKindProvider.notifier).select(initial);
  }

  void _hydrateSubsonic(SubsonicConfig config) {
    if (_hydrated && _hydratedKind == SelfHostedKind.subsonic) return;
    _hydrated = true;
    _hydratedKind = SelfHostedKind.subsonic;
    _urlController.text = config.baseUrl;
    _usernameController.text = config.username;
    _legacyAuth = config.legacyAuth;
  }

  void _hydrateNas(NasConfig config, SelfHostedKind kind) {
    if (_hydrated && _hydratedKind == kind) return;
    _hydrated = true;
    _hydratedKind = kind;
    _urlController.text = config.baseUrl;
    _usernameController.text = config.username;
    _rootPathController.text = config.rootPath;
    _webDavAuth = config.authMethod;
  }

  Future<void> _connect() async {
    final nasKind = _kind.nasKind;
    if (nasKind == null) {
      await _connectSubsonic();
    } else {
      await _connectNas(nasKind);
    }
  }

  Future<void> _connectSubsonic() async {
    final url = _urlController.text.trim();
    final username = _usernameController.text.trim();
    final password = _passwordController.text;
    try {
      validateSubsonicServiceUrl(url);
    } catch (error) {
      showAppNotification(
        error is ArgumentError ? error.message ?? '$error' : '$error',
        type: AppNotificationType.error,
      );
      return;
    }
    if (username.isEmpty) {
      showAppNotification(
        S.of(context).enterUsername,
        type: AppNotificationType.error,
      );
      return;
    }
    if (password.isEmpty) {
      showAppNotification(
        S.of(context).enterPassword,
        type: AppNotificationType.error,
      );
      return;
    }
    setState(() => _busy = true);
    try {
      final result = await ref
          .read(subsonicServiceProvider)
          .connect(
            baseUrl: url,
            username: username,
            password: password,
            legacyAuth: _legacyAuth,
          );
      if (!mounted) return;
      if (result.ok) {
        _passwordController.clear();
        final type = result.serverType ?? 'Subsonic';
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

  Future<void> _connectNas(NasKind nasKind) async {
    final url = _urlController.text.trim();
    final username = _usernameController.text.trim();
    final password = _passwordController.text;
    final isWebDav = nasKind == NasKind.webdav;
    final bearer = isWebDav && _webDavAuth == NasAuthMethod.bearer;
    String? rootPath;
    try {
      validateNasServiceUrl(url);
      if (isWebDav) {
        rootPath = normalizeNasRootPath(_rootPathController.text);
      }
    } catch (error) {
      showAppNotification(
        error is ArgumentError ? error.message ?? '$error' : '$error',
        type: AppNotificationType.error,
      );
      return;
    }
    if (!bearer && nasKind != NasKind.plex && username.isEmpty) {
      showAppNotification(
        S.of(context).enterUsername,
        type: AppNotificationType.error,
      );
      return;
    }
    if (password.isEmpty) {
      showAppNotification(
        bearer
            ? S.of(context).webDavTokenHint
            : nasKind == NasKind.plex
            ? S.of(context).enterPasswordOrToken
            : S.of(context).enterPassword,
        type: AppNotificationType.error,
      );
      return;
    }
    setState(() => _busy = true);
    try {
      final result = await ref
          .read(nasServiceProvider(nasKind))
          .connect(
            baseUrl: url,
            username: username,
            password: password,
            rootPath: rootPath,
            authMethod: isWebDav ? _webDavAuth : null,
            deviceId: nasKind == NasKind.plex ? _plexClientId : null,
          );
      if (!mounted) return;
      if (result.ok) {
        _passwordController.clear();
        final type = result.serverType ?? nasKind.title;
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

  /// Plex 开了两步验证之后密码登录走不通，改用登录码：
  /// 先跟 plex.tv 换一个 4 位码，用户在 plex.tv/link 里授权，再回来拿 token。
  Future<void> _loginWithPlex() async {
    final client = ref.read(nasServiceProvider(NasKind.plex)).plexClient;
    if (client == null) return;
    final result = await showPlexPinDialog(
      context,
      client: client,
      clientId: client.clientId,
    );
    if (result == null || !mounted) return;
    setState(() {
      _usernameController.clear();
      _passwordController.text = result.token;
      _plexClientId = result.clientId;
    });
    await _connectNas(NasKind.plex);
  }

  Future<void> _selectServer(String baseUrl) async {
    final nasKind = _kind.nasKind;
    setState(() => _busy = true);
    try {
      if (nasKind == null) {
        await switchSubsonicServer(ref, baseUrl);
      } else {
        await switchNasServer(ref, nasKind, baseUrl);
      }
      if (!mounted) return;
      setState(() {
        // 让 build 里的 hydrate 重新把新服务器的配置灌进表单。
        _hydrated = false;
        _passwordController.clear();
        _plexClientId = null;
      });
    } catch (error) {
      if (!mounted) return;
      showAppNotification('$error', type: AppNotificationType.error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _deleteServer(_SavedServer server) async {
    final s = S.of(context);
    final confirmed = await showKoyzeDialog<bool>(
      context: context,
      builder: (dialogContext) => KoyzeDialog(
        title: Text(s.deleteServer),
        content: Text(s.deleteServerConfirm(server.label)),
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
              s.deleteServer,
              style: const TextStyle(color: CupertinoColors.white),
            ),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final nasKind = _kind.nasKind;
    setState(() => _busy = true);
    try {
      if (nasKind == null) {
        await removeSubsonicServer(ref, server.baseUrl);
      } else {
        await removeNasServer(ref, nasKind, server.baseUrl);
      }
      if (!mounted) return;
      setState(() {
        _hydrated = false;
        _passwordController.clear();
      });
    } catch (error) {
      if (!mounted) return;
      showAppNotification('$error', type: AppNotificationType.error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 清空表单，从「再加一台」开始填。
  void _addServer() {
    setState(() {
      _hydrated = true;
      _hydratedKind = _kind;
      _urlController.clear();
      _usernameController.clear();
      _passwordController.clear();
      _rootPathController.clear();
      _webDavAuth = NasAuthMethod.basic;
      _plexClientId = null;
    });
  }

  Widget _serverTile(
    BuildContext context,
    _SavedServer server,
    String currentBaseUrl,
  ) {
    final on = AppColors.onScaffold(context);
    final muted = AppColors.mutedText(context);
    final accent = AppColors.accentOf(context);
    final selected = server.baseUrl == currentBaseUrl;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _busy || selected ? null : () => _selectServer(server.baseUrl),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 6),
        child: Row(
          children: [
            KoyzeIcon(
              selected
                  ? CupertinoIcons.checkmark_circle_fill
                  : CupertinoIcons.circle,
              size: 16,
              color: selected ? accent : muted,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    server.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: on,
                      fontSize: 13,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                    ),
                  ),
                  if (server.username.isNotEmpty)
                    Text(
                      server.username,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: muted, fontSize: 11),
                    ),
                ],
              ),
            ),
            FxIconButton(
              tooltip: S.of(context).deleteServer,
              icon: KoyzeIcon(CupertinoIcons.trash, size: 16, color: muted),
              onPressed: _busy ? null : () => _deleteServer(server),
            ),
          ],
        ),
      ),
    );
  }

  /// 手打 `/volume1/music` 太容易出错，直接列目录让人挑。
  Future<void> _browseWebDavRoot() async {
    final typedPassword = _passwordController.text;
    final bearer = _webDavAuth == NasAuthMethod.bearer;
    WebDavNasClient? tempClient;
    Future<List<WebDavDirectory>> Function(String) loader;
    try {
      final baseUrl = validateNasServiceUrl(_urlController.text.trim());
      if (typedPassword.isNotEmpty) {
        final client = tempClient = WebDavNasClient();
        final config = NasConfig(
          kind: NasKind.webdav,
          baseUrl: baseUrl,
          username: _usernameController.text.trim(),
          authMethod: _webDavAuth,
        );
        final secrets = bearer
            ? NasSecrets(token: typedPassword)
            : NasSecrets(password: typedPassword);
        loader = (path) => client.listDirectories(config, secrets, path);
      } else {
        final service = ref.read(nasServiceProvider(NasKind.webdav));
        await service.init();
        loader = service.listDirectories;
      }
    } catch (error) {
      showAppNotification(
        error is ArgumentError ? error.message ?? '$error' : '$error',
        type: AppNotificationType.error,
      );
      return;
    }
    if (!mounted) {
      tempClient?.dispose();
      return;
    }
    final picked = await showWebDavDirectoryPicker(
      context,
      load: loader,
      onDispose: tempClient?.dispose,
      initialPath: _rootPathController.text.trim().isEmpty
          ? '/'
          : _rootPathController.text.trim(),
    );
    if (picked != null && mounted) {
      setState(() => _rootPathController.text = picked);
    }
  }

  Future<void> _disconnect() async {
    setState(() => _busy = true);
    try {
      final kind = _kind;
      final nasKind = kind.nasKind;
      if (nasKind == null) {
        await ref.read(subsonicServiceProvider).disconnect();
      } else {
        await ref.read(nasServiceProvider(nasKind)).disconnect();
      }
      if (!mounted) return;
      _passwordController.clear();
      showAppNotification(
        S.of(context).disconnected(kind.title),
        type: AppNotificationType.info,
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    _seedInitialKind();
    final kind = ref.watch(selfHostedKindProvider);
    final nasKind = kind.nasKind;
    final subsonicConfig = ref.watch(subsonicConfigProvider);
    final subsonicConnected = ref.watch(subsonicConnectedProvider);
    final nasConfig = nasKind == null
        ? null
        : ref.watch(nasConfigProvider(nasKind));
    final nasConnected = nasKind == null
        ? false
        : ref.watch(nasConnectedProvider(nasKind));
    if (nasKind == null) {
      _hydrateSubsonic(subsonicConfig);
    } else {
      _hydrateNas(nasConfig!, kind);
    }
    final savedServers = nasKind == null
        ? [
            for (final server in ref.watch(subsonicServersProvider))
              _SavedServer(
                baseUrl: server.baseUrl,
                label: server.hostLabel,
                username: server.username,
              ),
          ]
        : [
            for (final server in ref.watch(nasServersProvider(nasKind)))
              _SavedServer(
                baseUrl: server.baseUrl,
                label: server.hostLabel,
                username: server.username,
              ),
          ];
    final currentBaseUrl = nasKind == null
        ? subsonicConfig.baseUrl
        : nasConfig!.baseUrl;
    final currentQuality = nasKind == null
        ? ref.watch(subsonicStreamQualityProvider)
        : ref.watch(nasStreamQualityProvider(nasKind));
    final connected = nasKind == null ? subsonicConnected : nasConnected;
    final hostLabel = nasKind == null
        ? subsonicConfig.hostLabel
        : nasConfig!.hostLabel;
    final username = nasKind == null
        ? subsonicConfig.username
        : nasConfig!.username;
    final on = AppColors.onScaffold(context);
    final muted = AppColors.mutedText(context);

    if (DesktopShellScope.isDesktopOf(context)) {
      return _buildDesktopView(
        context,
        kind: kind,
        nasConfig: nasConfig,
        savedServers: savedServers,
        currentBaseUrl: currentBaseUrl,
        currentQuality: currentQuality,
        connected: connected,
        hostLabel: hostLabel,
        username: username,
      );
    }

    return CupertinoPageScaffold(
      backgroundColor: AppColors.scaffold(context),
      navigationBar: KoyzePageAppBar(title: S.of(context).nasServerTitle),
      child: ListView(
        padding: koyzeAppBarContentPadding(context, bottom: 32),
        children: [
          Stack(
            children: [
              // Keep both glass panels in the viewport's render pass. The
              // nested panel would otherwise sample an offscreen texture
              // whose origin shifts as the outer form scrolls out of view.
              Positioned.fill(
                child: IgnorePointer(
                  child: GlassSurface(
                    style: AppGlassStyle.regular,
                    solidBehind: true,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.fromBorderSide(
                      AppGlass.hairline(context, emphasized: false),
                    ),
                    child: const SizedBox.expand(),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final option in SelfHostedKind.values)
                          KoyzeChoicePill(
                            label: option.chipLabel,
                            icon: option.icon,
                            selected: kind == option,
                            onPressed: _busy
                                ? null
                                : () => _selectKind(option),
                          ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Text(
                      kind.intro,
                      style: TextStyle(
                        color: muted,
                        fontSize: 13,
                        height: 1.4,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            S.of(context).savedServers,
                            style: TextStyle(
                              color: muted,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        CupertinoButton(
                          onPressed: _busy ? null : _addServer,
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          minimumSize: const Size(0, 30),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const KoyzeIcon(CupertinoIcons.add, size: 16),
                              const SizedBox(width: 4),
                              Text(
                                S.of(context).addServer,
                                style: const TextStyle(fontSize: 12),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    if (savedServers.isEmpty)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Text(
                          S.of(context).noServersYet,
                          style: TextStyle(color: muted, fontSize: 12),
                        ),
                      )
                    else
                      for (final server in savedServers)
                        _serverTile(context, server, currentBaseUrl),
                    const SizedBox(height: 12),
                    _field(
                      label: S.of(context).serverAddress,
                      child: CupertinoTextField(
                        controller: _urlController,
                        focusNode: _urlFocus,
                        enabled: !_busy,
                        keyboardType: desktopSafeKeyboardType(
                          TextInputType.url,
                        ),
                        autocorrect: false,
                        enableSuggestions: false,
                        style: TextStyle(color: on, fontSize: 14),
                        placeholder: kind.urlHint,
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
                          placeholderStyle: TextStyle(
                            color: muted,
                            fontSize: 13,
                          ),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 12,
                          ),
                          decoration: _fieldDecoration(),
                          suffix: CupertinoButton(
                            onPressed: _busy ? null : _browseWebDavRoot,
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            minimumSize: const Size(0, 32),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                KoyzeIcon(
                                  CupertinoIcons.folder_open,
                                  size: 16,
                                  color: AppColors.accentOf(context),
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  S.of(context).browseDirectory,
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: AppColors.accentOf(context),
                                  ),
                                ),
                              ],
                            ),
                          ),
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
                                _webDavAuth == NasAuthMethod.basic ? 0 : 1,
                            selectedTextStyle: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: on,
                            ),
                            unselectedTextStyle: TextStyle(
                              fontSize: 12,
                              color: AppColors.secondaryText(context),
                            ),
                            segments: [
                              GlassSegment(
                                label: S.of(context).webDavBasicAuth,
                              ),
                              GlassSegment(
                                label: S.of(context).webDavBearerAuth,
                              ),
                            ],
                            onSegmentSelected: (index) {
                              if (_busy) return;
                              setState(
                                () => _webDavAuth = index == 0
                                    ? NasAuthMethod.basic
                                    : NasAuthMethod.bearer,
                              );
                            },
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),
                    ],
                    if (!_isWebDav || _webDavAuth == NasAuthMethod.basic) ...[
                      _field(
                        label: kind == SelfHostedKind.plex
                            ? S.of(context).usernameOptional
                            : S.of(context).username,
                        child: CupertinoTextField(
                          controller: _usernameController,
                          enabled: !_busy,
                          autocorrect: false,
                          enableSuggestions: false,
                          style: TextStyle(color: on, fontSize: 14),
                          placeholder: kind == SelfHostedKind.plex
                              ? S.of(context).plexAccountHint
                              : S.of(context).serverLoginName,
                          placeholderStyle: TextStyle(
                            color: muted,
                            fontSize: 13,
                          ),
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
                      label: _isWebDav && _webDavAuth == NasAuthMethod.bearer
                          ? S.of(context).webDavBearerAuth
                          : kind == SelfHostedKind.plex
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
                            : _isWebDav && _webDavAuth == NasAuthMethod.bearer
                            ? S.of(context).webDavTokenHint
                            : kind == SelfHostedKind.plex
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
                          onPressed: () => setState(
                            () => _obscurePassword = !_obscurePassword,
                          ),
                        ),
                      ),
                    ),
                    if (kind == SelfHostedKind.plex) ...[
                      const SizedBox(height: 6),
                      Align(
                        alignment: Alignment.centerRight,
                        child: CupertinoButton(
                          onPressed: _busy ? null : _loginWithPlex,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const KoyzeIcon(
                                CupertinoIcons.square_arrow_right,
                                size: 16,
                              ),
                              const SizedBox(width: 4),
                              Text(
                                S.of(context).plexPinLogin,
                                style: const TextStyle(fontSize: 13),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                    if (kind == SelfHostedKind.subsonic) ...[
                      const SizedBox(height: 8),
                      GlassSurface(
                        style: AppGlassStyle.regular,
                        solidBehind: true,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.fromBorderSide(
                          AppGlass.hairline(context, emphasized: false),
                        ),
                        padding: const EdgeInsets.all(12),
                        child: Row(
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    S.of(context).legacyAuth,
                                    style: TextStyle(
                                      color: on,
                                      fontSize: 13,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    S.of(context).legacyAuthHint,
                                    style: TextStyle(
                                      color: muted,
                                      fontSize: 11,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            FxSwitch(
                              value: _legacyAuth,
                              onChanged: _busy
                                  ? null
                                  : (value) =>
                                        setState(() => _legacyAuth = value),
                            ),
                          ],
                        ),
                      ),
                    ],
                    if (_supportsTranscoding) ...[
                      const SizedBox(height: 12),
                      _field(
                        label: S.of(context).streamQuality,
                        child: Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final quality in kNasQualityOptions)
                              KoyzeChoicePill(
                                label: _qualityLabel(context, quality),
                                selected: currentQuality == quality,
                                onPressed: _busy
                                    ? null
                                    : () => _setQuality(quality),
                              ),
                          ],
                        ),
                      ),
                    ],
                    const SizedBox(height: 16),
                    SizedBox(
                      width: double.infinity,
                      child: CupertinoButton.filled(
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
                    ),
                    if (connected) ...[
                      const SizedBox(height: 8),
                      SizedBox(
                        width: double.infinity,
                        child: CupertinoButton(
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
                              style: TextStyle(
                                color: AppColors.accentOf(context),
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        S
                            .of(context)
                            .currentConnection(
                              kind.title,
                              hostLabel,
                              username.isEmpty ? null : username,
                            ),
                        style: TextStyle(color: muted, fontSize: 12),
                      ),
                      if (_isWebDav) ...[
                        const SizedBox(height: 6),
                        Text(
                          '${S.of(context).webDavRootPath}: ${nasConfig?.rootPath ?? '/'}'
                          ' · ${S.of(context).webDavAuthMethod}: '
                          '${(nasConfig?.authMethod ?? NasAuthMethod.basic) == NasAuthMethod.bearer ? S.of(context).webDavBearerAuth : S.of(context).webDavBasicAuth}',
                          style: TextStyle(color: muted, fontSize: 12),
                        ),
                      ],
                    ],
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildDesktopView(
    BuildContext context, {
    required SelfHostedKind kind,
    required NasConfig? nasConfig,
    required List<_SavedServer> savedServers,
    required String currentBaseUrl,
    required String currentQuality,
    required bool connected,
    required String hostLabel,
    required String username,
  }) {
    final s = S.of(context);
    final on = AppColors.onScaffold(context);
    final muted = AppColors.mutedText(context);

    return DesktopSubpageScaffold(
      title: s.nasServerTitle,
      maxWidth: 1220,
      badge: DesktopStatusPill(
        label: connected
            ? '${kind.title} · ${s.en ? 'Connected' : '已连接'}'
            : kind.title,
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
        breakpoint: 840,
        leftWidth: 320,
        left: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            DesktopWorkbenchCard(
              title: s.en ? 'Server Type' : '服务协议',
              icon: CupertinoIcons.square_grid_2x2,
              padding: const EdgeInsets.fromLTRB(12, 14, 12, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final option in SelfHostedKind.values) ...[
                    DesktopInteractiveRow(
                      semanticLabel: option.chipLabel,
                      selected: kind == option,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 9,
                      ),
                      onTap: _busy ? null : () => _selectKind(option),
                      child: Row(
                        children: [
                          KoyzeIcon(
                            option.icon,
                            size: 17,
                            color: kind == option
                                ? AppColors.accentOf(context)
                                : AppColors.secondaryText(context),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              option.chipLabel,
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: kind == option
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                                color: on,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 2),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 14),
            DesktopWorkbenchCard(
              title: s.savedServers,
              icon: CupertinoIcons.tray_2,
              padding: const EdgeInsets.fromLTRB(12, 14, 12, 12),
              trailing: DesktopActionButton(
                icon: CupertinoIcons.add,
                label: s.addServer,
                compact: true,
                onTap: _busy ? null : _addServer,
              ),
              child: savedServers.isEmpty
                  ? Text(
                      s.noServersYet,
                      style: TextStyle(color: muted, fontSize: 12.5),
                    )
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final server in savedServers) ...[
                          DesktopInteractiveRow(
                            semanticLabel: server.label,
                            selected: server.baseUrl == currentBaseUrl,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 8,
                            ),
                            onTap: _busy
                                ? null
                                : () => _selectServer(server.baseUrl),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        server.label,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 13,
                                          fontWeight:
                                              server.baseUrl == currentBaseUrl
                                              ? FontWeight.w700
                                              : FontWeight.w500,
                                          color: on,
                                        ),
                                      ),
                                      if (server.username.isNotEmpty) ...[
                                        const SizedBox(height: 2),
                                        Text(
                                          server.username,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 11.5,
                                            color: muted,
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                                TvFocusable(
                                  semanticLabel: s.deleteServer,
                                  borderRadius: BorderRadius.circular(7),
                                  onTap: _busy
                                      ? null
                                      : () => _deleteServer(server),
                                  builder: (context, focused, hovered) =>
                                      Container(
                                        padding: const EdgeInsets.all(5),
                                        decoration: BoxDecoration(
                                          color: (hovered || focused)
                                              ? AppColors.error.withValues(
                                                  alpha: 0.14,
                                                )
                                              : null,
                                          borderRadius: BorderRadius.circular(
                                            7,
                                          ),
                                        ),
                                        child: const KoyzeIcon(
                                          CupertinoIcons.trash,
                                          size: 14,
                                          color: AppColors.error,
                                        ),
                                      ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 2),
                        ],
                      ],
                    ),
            ),
          ],
        ),
        right: DesktopWorkbenchCard(
          title: kind.title,
          subtitle: kind.intro,
          icon: kind.icon,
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
                    placeholder: kind.urlHint,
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
                  child: Row(
                    children: [
                      Expanded(
                        child: TvTextEntry(
                          builder: (field) => CupertinoTextField(
                            controller: _rootPathController,
                            focusNode: field,
                            enabled: !_busy,
                            autocorrect: false,
                            enableSuggestions: false,
                            style: TextStyle(color: on, fontSize: 13.5),
                            placeholder: s.webDavRootPathHint,
                            placeholderStyle: TextStyle(
                              color: muted,
                              fontSize: 13,
                            ),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 10,
                            ),
                            decoration: _fieldDecoration(),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      DesktopActionButton(
                        icon: CupertinoIcons.folder_open,
                        label: s.browseDirectory,
                        onTap: _busy ? null : _browseWebDavRoot,
                      ),
                    ],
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
                    selected: _webDavAuth,
                    onSelected: (method) {
                      if (!_busy) setState(() => _webDavAuth = method);
                    },
                  ),
                ),
                const SizedBox(height: 12),
              ],
              if (!_isWebDav || _webDavAuth == NasAuthMethod.basic) ...[
                _field(
                  label: kind == SelfHostedKind.plex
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
                      placeholder: kind == SelfHostedKind.plex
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
                label: _isWebDav && _webDavAuth == NasAuthMethod.bearer
                    ? s.webDavBearerAuth
                    : kind == SelfHostedKind.plex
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
                        : _isWebDav && _webDavAuth == NasAuthMethod.bearer
                        ? s.webDavTokenHint
                        : kind == SelfHostedKind.plex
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
              if (kind == SelfHostedKind.plex) ...[
                const SizedBox(height: 10),
                Align(
                  alignment: Alignment.centerRight,
                  child: DesktopActionButton(
                    icon: CupertinoIcons.square_arrow_right,
                    label: s.plexPinLogin,
                    onTap: _busy ? null : _loginWithPlex,
                  ),
                ),
              ],
              if (kind == SelfHostedKind.subsonic) ...[
                const SizedBox(height: 12),
                DesktopInteractiveRow(
                  semanticLabel: s.legacyAuth,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                  onTap: _busy
                      ? null
                      : () => setState(() => _legacyAuth = !_legacyAuth),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              s.legacyAuth,
                              style: TextStyle(
                                color: on,
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              s.legacyAuthHint,
                              style: TextStyle(color: muted, fontSize: 11.5),
                            ),
                          ],
                        ),
                      ),
                      FxSwitch(
                        value: _legacyAuth,
                        onChanged: _busy
                            ? null
                            : (value) => setState(() => _legacyAuth = value),
                      ),
                    ],
                  ),
                ),
              ],
              if (_supportsTranscoding) ...[
                const SizedBox(height: 14),
                _field(
                  label: s.streamQuality,
                  child: DesktopFilterPillBar<String>(
                    items: [
                      for (final quality in kNasQualityOptions)
                        (
                          value: quality,
                          label: _qualityLabel(context, quality),
                          count: null,
                          icon: null,
                        ),
                    ],
                    selected: currentQuality,
                    onSelected: (quality) {
                      if (!_busy) _setQuality(quality);
                    },
                  ),
                ),
              ],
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
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        s.currentConnection(
                          kind.title,
                          hostLabel,
                          username.isEmpty ? null : username,
                        ),
                        style: TextStyle(color: on, fontSize: 12.5),
                      ),
                      if (_isWebDav) ...[
                        const SizedBox(height: 4),
                        Text(
                          '${s.webDavRootPath}: ${nasConfig?.rootPath ?? '/'}'
                          ' · ${s.webDavAuthMethod}: '
                          '${(nasConfig?.authMethod ?? NasAuthMethod.basic) == NasAuthMethod.bearer ? s.webDavBearerAuth : s.webDavBasicAuth}',
                          style: TextStyle(color: muted, fontSize: 11.5),
                        ),
                      ],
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

class _SavedServer {
  const _SavedServer({
    required this.baseUrl,
    required this.label,
    required this.username,
  });

  final String baseUrl;
  final String label;
  final String username;
}
