// Copyright 2024 Koyze Contributors
// Licensed under the Apache License, Version 2.0

import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/widgets/app_notification.dart';
import '../../../core/widgets/desktop_subpage_kit.dart';
import '../../../core/widgets/fx_icon_button.dart';
import '../../../core/widgets/fx_switch.dart';
import '../../../core/widgets/gradient_bar_backgrounds.dart';
import '../../../core/widgets/koyze_page_app_bar.dart';
import '../../../core/widgets/root_shell_layout.dart';
import '../../../core/widgets/tv_focusable.dart';
import '../../../l10n/app_strings.dart';
import '../domain/ai_config.dart';
import 'ai_failure_text.dart';
import 'ai_provider.dart';

import 'package:koyze/core/widgets/koyze_icon.dart';
/// AI 服务配置：地址、密钥、模型。
///
/// 只有地址和模型名落盘；密钥写进系统安全存储，按接口地址做命名空间隔离。
class AiSettingsScreen extends ConsumerStatefulWidget {
  const AiSettingsScreen({super.key});

  @override
  ConsumerState<AiSettingsScreen> createState() => _AiSettingsScreenState();
}

class _AiSettingsScreenState extends ConsumerState<AiSettingsScreen> {
  final _baseUrl = TextEditingController();
  final _apiKey = TextEditingController();
  final _model = TextEditingController();
  bool _hasStoredKey = false;
  bool _hydrated = false;
  bool _keyChecked = false;
  bool _busy = false;
  bool _obscure = true;

  @override
  void dispose() {
    _baseUrl.dispose();
    _apiKey.dispose();
    _model.dispose();
    super.dispose();
  }

  void _hydrate(AiConfig config) {
    // 首次 build 时配置还没从磁盘读回来，状态是空的；不能拿空值当「已填过」，
    // 否则读回来之后输入框再也填不上。
    if (!_hydrated) {
      if (config.baseUrl.isEmpty && config.model.isEmpty) return;
      _hydrated = true;
      _baseUrl.text = config.baseUrl;
      _model.text = config.model;
    }
    _checkStoredKey(config);
  }

  /// 已保存过密钥时把提示语换成「留空即保留」。要等配置读回来才知道问哪个地址。
  void _checkStoredKey(AiConfig config) {
    if (_keyChecked || config.baseUrl.isEmpty) return;
    _keyChecked = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final key = await ref.read(aiConfigProvider.notifier).loadKey();
      if (!mounted) return;
      if (key != null && key.isNotEmpty) setState(() => _hasStoredKey = true);
    });
  }

  /// 带上开关状态：只改地址/模型时不能把工具调用的选择顺手重置掉。
  AiConfig get _config => ref
      .read(aiConfigProvider)
      .copyWith(baseUrl: _baseUrl.text, model: _model.text);

  Future<void> _save() async {
    final s = S.of(context);
    final config = _config;
    if (config.validate() != null) {
      showAppNotification(s.aiConfigInvalid, type: AppNotificationType.error);
      return;
    }
    setState(() => _busy = true);
    try {
      final notifier = ref.read(aiConfigProvider.notifier);
      final key = _apiKey.text.trim();
      if (key.isNotEmpty) {
        await notifier.saveKey(key, baseUrl: config.baseUrl);
      }
      await notifier.save(config);
      // 密钥不在 config 里，只改密钥时配置状态不会变化；显式刷新让
      // 推荐页的 AI 入口立刻反映新的密钥状态。
      ref.invalidate(aiApiKeyProvider);
      if (!mounted) return;
      showAppNotification(s.aiConfigSaved, type: AppNotificationType.success);
      Navigator.pop(context);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 开关即时生效：用户改完不用再点保存，也不会因为忘了保存而看着没反应。
  Future<void> _applyFlags(
    AiConfig current, {
    bool? toolsEnabled,
    bool? allowActions,
    bool? allowDestructiveActions,
  }) async {
    await ref
        .read(aiConfigProvider.notifier)
        .save(
          current.copyWith(
            toolsEnabled: toolsEnabled,
            allowActions: allowActions,
            allowDestructiveActions: allowDestructiveActions,
          ),
        );
  }

  Future<void> _test() async {
    final s = S.of(context);
    final config = _config;
    if (config.validate() != null) {
      showAppNotification(s.aiConfigInvalid, type: AppNotificationType.error);
      return;
    }
    setState(() => _busy = true);
    try {
      final notifier = ref.read(aiConfigProvider.notifier);
      final typed = _apiKey.text.trim();
      final key = typed.isNotEmpty
          ? typed
          : await notifier.loadKey(baseUrl: config.baseUrl);
      if (key == null || key.isEmpty) {
        if (!mounted) return;
        showAppNotification(
          s.aiErrorUnauthorized,
          type: AppNotificationType.error,
        );
        return;
      }
      await ref
          .read(aiClientProvider)
          .complete(
            config: config,
            apiKey: key,
            messages: const [AiMessage(AiRole.user, 'ping')],
            maxTokens: 8,
            temperature: 0,
            timeout: const Duration(seconds: 30),
          );
      if (!mounted) return;
      showAppNotification(s.aiTestOk, type: AppNotificationType.success);
    } on AiException catch (error) {
      if (!mounted) return;
      showAppNotification(
        aiFailureText(s, error.kind),
        type: AppNotificationType.error,
      );
    } catch (_) {
      if (!mounted) return;
      showAppNotification(s.aiErrorNetwork, type: AppNotificationType.error);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _buildToggle(
    BuildContext context, {
    required String title,
    required String subtitle,
    required bool value,
    required ValueChanged<bool>? onChanged,
    bool enabled = true,
  }) {
    final onSurface = AppColors.onScaffold(context);
    final active = enabled && onChanged != null;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: TextStyle(
                  fontSize: 14,
                  color: active ? onSurface : onSurface.withValues(alpha: 0.45),
                ),
              ),
              const SizedBox(height: 3),
              Text(
                subtitle,
                style: TextStyle(
                  fontSize: 12,
                  height: 1.4,
                  color: AppColors.mutedText(context),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 12),
        Padding(
          padding: const EdgeInsets.only(top: 2),
          child: FxSwitch(value: value, onChanged: active ? onChanged : null),
        ),
      ],
    );
  }

  Widget _groupedCard(
    BuildContext context, {
    required EdgeInsets padding,
    required Widget child,
  }) {
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: AppColors.cardSurface(context),
        borderRadius: BorderRadius.circular(18),
        border: Border.fromBorderSide(AppGlass.hairline(context)),
      ),
      child: child,
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final config = ref.watch(aiConfigProvider);
    _hydrate(config);

    final onSurface = AppColors.onScaffold(context);
    final muted = AppColors.mutedText(context);
    final fieldDecoration = BoxDecoration(
      color: AppColors.fill(context),
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: AppColors.hairline(context), width: 0.8),
    );

    if (DesktopShellScope.isDesktopOf(context)) {
      return DesktopSubpageScaffold(
        title: s.aiSettingsTitle,
        maxWidth: 1180,
        badge: DesktopStatusPill(
          label: config.isConfigured
              ? (config.model.trim().isNotEmpty
                    ? config.model.trim()
                    : (s.en ? 'Configured' : '已配置'))
              : s.aiNotConfigured,
          color: config.isConfigured ? AppColors.success : AppColors.warning,
          showDot: true,
        ),
        actions: [
          DesktopActionButton(
            icon: CupertinoIcons.antenna_radiowaves_left_right,
            label: _busy ? s.aiTesting : s.aiTestConnection,
            loading: _busy,
            onTap: _busy ? null : _test,
          ),
          DesktopActionButton(
            icon: CupertinoIcons.checkmark,
            label: s.save,
            primary: true,
            loading: _busy,
            onTap: _busy ? null : _save,
          ),
        ],
        body: DesktopSplitWorkbench(
          breakpoint: 820,
          leftFlex: 6,
          rightFlex: 6,
          left: DesktopWorkbenchCard(
            title: s.en ? 'Model & Endpoint' : '接口与模型配置',
            icon: CupertinoIcons.cloud,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(s.aiBaseUrl, style: TextStyle(fontSize: 12, color: muted)),
                const SizedBox(height: 5),
                TvTextEntry(
                  builder: (field) => CupertinoTextField(
                    focusNode: field,
                    controller: _baseUrl,
                    enabled: !_busy,
                    keyboardType: TextInputType.url,
                    autocorrect: false,
                    placeholder: s.aiBaseUrlHint,
                    placeholderStyle: TextStyle(color: muted, fontSize: 13.5),
                    style: TextStyle(color: onSurface, fontSize: 13.5),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    decoration: fieldDecoration,
                  ),
                ),
                const SizedBox(height: 14),
                Text(s.aiModel, style: TextStyle(fontSize: 12, color: muted)),
                const SizedBox(height: 5),
                TvTextEntry(
                  builder: (field) => CupertinoTextField(
                    focusNode: field,
                    controller: _model,
                    enabled: !_busy,
                    autocorrect: false,
                    placeholder: s.aiModelHint,
                    placeholderStyle: TextStyle(color: muted, fontSize: 13.5),
                    style: TextStyle(color: onSurface, fontSize: 13.5),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    decoration: fieldDecoration,
                  ),
                ),
                const SizedBox(height: 14),
                Text(s.aiApiKey, style: TextStyle(fontSize: 12, color: muted)),
                const SizedBox(height: 5),
                TvTextEntry(
                  builder: (field) => CupertinoTextField(
                    focusNode: field,
                    controller: _apiKey,
                    enabled: !_busy,
                    obscureText: _obscure,
                    autocorrect: false,
                    enableSuggestions: false,
                    placeholder: _hasStoredKey
                        ? s.aiApiKeyStoredHint
                        : s.aiApiKeyHint,
                    placeholderStyle: TextStyle(color: muted, fontSize: 13.5),
                    style: TextStyle(color: onSurface, fontSize: 13.5),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    decoration: fieldDecoration,
                    suffix: TvFocusable(
                      semanticLabel: _obscure ? '显示密钥' : '隐藏密钥',
                      borderRadius: BorderRadius.circular(8),
                      onTap: () => setState(() => _obscure = !_obscure),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        child: KoyzeIcon(
                          _obscure
                              ? CupertinoIcons.eye_slash
                              : CupertinoIcons.eye,
                          size: 17,
                          color: muted,
                        ),
                      ),
                    ),
                    onChanged: (value) {
                      final has = value.trim().isNotEmpty;
                      if (has != _hasStoredKey) {
                        setState(() => _hasStoredKey = _hasStoredKey && !has);
                      }
                    },
                  ),
                ),
              ],
            ),
          ),
          right: DesktopWorkbenchCard(
            title: s.en ? 'Permissions' : '工具与权限控制',
            subtitle: s.aiSettingsIntro,
            icon: CupertinoIcons.shield,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                DesktopInteractiveRow(
                  semanticLabel: s.aiToolsTitle,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 8,
                  ),
                  onTap: _busy
                      ? null
                      : () => _applyFlags(
                          config,
                          toolsEnabled: !config.toolsEnabled,
                        ),
                  child: _buildToggle(
                    context,
                    title: s.aiToolsTitle,
                    subtitle: s.aiToolsSubtitle,
                    value: config.toolsEnabled,
                    onChanged: _busy
                        ? null
                        : (value) => _applyFlags(config, toolsEnabled: value),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Container(
                    height: 0.6,
                    color: AppColors.hairline(context),
                  ),
                ),
                DesktopInteractiveRow(
                  semanticLabel: s.aiActionsTitle,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 8,
                  ),
                  onTap: _busy || !config.toolsEnabled
                      ? null
                      : () => _applyFlags(
                          config,
                          allowActions: !config.allowActions,
                        ),
                  child: _buildToggle(
                    context,
                    title: s.aiActionsTitle,
                    subtitle: s.aiActionsSubtitle,
                    value: config.allowActions,
                    enabled: config.toolsEnabled,
                    onChanged: _busy
                        ? null
                        : (value) => _applyFlags(config, allowActions: value),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Container(
                    height: 0.6,
                    color: AppColors.hairline(context),
                  ),
                ),
                DesktopInteractiveRow(
                  semanticLabel: s.aiDestructiveTitle,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 8,
                  ),
                  onTap: _busy || !config.toolsEnabled || !config.allowActions
                      ? null
                      : () => _applyFlags(
                          config,
                          allowDestructiveActions:
                              !config.allowDestructiveActions,
                        ),
                  child: _buildToggle(
                    context,
                    title: s.aiDestructiveTitle,
                    subtitle: s.aiDestructiveSubtitle,
                    value: config.allowDestructiveActions,
                    enabled: config.toolsEnabled && config.allowActions,
                    onChanged: _busy
                        ? null
                        : (value) => _applyFlags(
                            config,
                            allowDestructiveActions: value,
                          ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    Widget buildConnectionCard({required bool compact}) {
      final fieldPad = EdgeInsets.symmetric(
        horizontal: 12,
        vertical: compact ? 9 : 11,
      );
      final fieldGap = compact ? 10.0 : 14.0;
      return _groupedCard(
        context,
        padding: EdgeInsets.all(compact ? 14 : 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(s.aiBaseUrl, style: TextStyle(fontSize: 12, color: muted)),
            const SizedBox(height: 5),
            CupertinoTextField(
              controller: _baseUrl,
              enabled: !_busy,
              keyboardType: TextInputType.url,
              autocorrect: false,
              placeholder: s.aiBaseUrlHint,
              placeholderStyle: TextStyle(color: muted, fontSize: 13.5),
              style: TextStyle(color: onSurface, fontSize: 13.5),
              padding: fieldPad,
              decoration: fieldDecoration,
            ),
            SizedBox(height: fieldGap),
            Text(s.aiModel, style: TextStyle(fontSize: 12, color: muted)),
            const SizedBox(height: 5),
            CupertinoTextField(
              controller: _model,
              enabled: !_busy,
              autocorrect: false,
              placeholder: s.aiModelHint,
              placeholderStyle: TextStyle(color: muted, fontSize: 13.5),
              style: TextStyle(color: onSurface, fontSize: 13.5),
              padding: fieldPad,
              decoration: fieldDecoration,
            ),
            SizedBox(height: fieldGap),
            Text(s.aiApiKey, style: TextStyle(fontSize: 12, color: muted)),
            const SizedBox(height: 5),
            CupertinoTextField(
              controller: _apiKey,
              enabled: !_busy,
              obscureText: _obscure,
              autocorrect: false,
              enableSuggestions: false,
              placeholder: _hasStoredKey ? s.aiApiKeyStoredHint : s.aiApiKeyHint,
              placeholderStyle: TextStyle(color: muted, fontSize: 13.5),
              style: TextStyle(color: onSurface, fontSize: 13.5),
              padding: fieldPad,
              decoration: fieldDecoration,
              suffix: FxIconButton(
                icon: KoyzeIcon(
                  _obscure ? CupertinoIcons.eye_slash : CupertinoIcons.eye,
                  size: 19,
                ),
                onPressed: () => setState(() => _obscure = !_obscure),
              ),
              onChanged: (value) {
                final has = value.trim().isNotEmpty;
                if (has != _hasStoredKey) {
                  // 输入框里有内容时提示语不再强调「已保存」，避免误以为要重填。
                  setState(() => _hasStoredKey = _hasStoredKey && !has);
                }
              },
            ),
            SizedBox(height: compact ? 14 : 18),
            Row(
              children: [
                Expanded(
                  child: CupertinoButton(
                    padding: EdgeInsets.zero,
                    minimumSize: Size.zero,
                    onPressed: _busy ? null : _test,
                    child: Container(
                      padding: EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: compact ? 10 : 12,
                      ),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: AppColors.cardBorder(context),
                        ),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          KoyzeIcon(
                            CupertinoIcons.antenna_radiowaves_left_right,
                            size: 17,
                            color: AppColors.accentOf(context),
                          ),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              _busy ? s.aiTesting : s.aiTestConnection,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w500,
                                color: AppColors.accentOf(context),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: CupertinoButton.filled(
                    padding: EdgeInsets.symmetric(
                      vertical: compact ? 10 : 12,
                    ),
                    borderRadius: BorderRadius.circular(12),
                    onPressed: _busy ? null : _save,
                    child: Text(
                      s.save,
                      style: const TextStyle(fontSize: 13.5),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      );
    }

    Widget buildPermissionsCard({required bool compact}) {
      final divider = Padding(
        padding: EdgeInsets.symmetric(vertical: compact ? 9 : 12),
        child: Container(height: 0.6, color: AppColors.hairline(context)),
      );
      return _groupedCard(
        context,
        padding: EdgeInsets.all(compact ? 14 : 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              s.aiSettingsIntro,
              style: TextStyle(
                fontSize: compact ? 12 : 12.5,
                height: 1.45,
                color: muted,
              ),
            ),
            divider,
            _buildToggle(
              context,
              title: s.aiToolsTitle,
              subtitle: s.aiToolsSubtitle,
              value: config.toolsEnabled,
              onChanged: _busy
                  ? null
                  : (value) => _applyFlags(config, toolsEnabled: value),
            ),
            divider,
            _buildToggle(
              context,
              title: s.aiActionsTitle,
              subtitle: s.aiActionsSubtitle,
              value: config.allowActions,
              enabled: config.toolsEnabled,
              onChanged: _busy
                  ? null
                  : (value) => _applyFlags(config, allowActions: value),
            ),
            divider,
            _buildToggle(
              context,
              title: s.aiDestructiveTitle,
              subtitle: s.aiDestructiveSubtitle,
              value: config.allowDestructiveActions,
              enabled: config.toolsEnabled && config.allowActions,
              onChanged: _busy
                  ? null
                  : (value) => _applyFlags(
                      config,
                      allowDestructiveActions: value,
                    ),
            ),
          ],
        ),
      );
    }

    return CupertinoPageScaffold(
      backgroundColor: AppColors.scaffold(context),
      navigationBar: KoyzePageAppBar(title: s.aiSettingsTitle),
      child: ShellContentFrame(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final twoColumns = constraints.maxWidth >= 560;
            final compact = twoColumns && MediaQuery.sizeOf(context).height < 520;
            return ListView(
              padding: koyzeAppBarContentPadding(
                context,
                extra: compact ? 8 : 12,
                bottom: compact ? 18 : 28,
              ),
              children: twoColumns
                  ? [
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            flex: 11,
                            child: buildConnectionCard(compact: compact),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            flex: 10,
                            child: buildPermissionsCard(compact: compact),
                          ),
                        ],
                      ),
                    ]
                  : [
                      buildConnectionCard(compact: false),
                      const SizedBox(height: 12),
                      buildPermissionsCard(compact: false),
                    ],
            );
          },
        ),
      ),
    );
  }
}
