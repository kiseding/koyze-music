import 'package:flutter/cupertino.dart';
import 'package:koyze/l10n/app_strings.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/theme/app_colors.dart';
import '../../cloud/presentation/cloud_provider.dart';
import 'sync_server_field.dart';

import 'package:koyze/core/widgets/koyze_icon.dart';
const startupCloudLoginPromptSeenKey = 'startup_cloud_login_prompt_seen';

/// 首次启动门控：未登录且从未跳过时，第一屏显示全屏登录页；
/// 登录成功或点击跳过后进入主界面。
class StartupCloudLoginPrompt extends ConsumerStatefulWidget {
  const StartupCloudLoginPrompt({super.key, required this.child, this.onReady});

  final Widget child;
  final VoidCallback? onReady;

  @override
  ConsumerState<StartupCloudLoginPrompt> createState() =>
      _StartupCloudLoginPromptState();
}

class _StartupCloudLoginPromptState
    extends ConsumerState<StartupCloudLoginPrompt> {
  final _loginNavigatorKey = GlobalKey<NavigatorState>();
  bool? _showLogin;

  @override
  void initState() {
    super.initState();
    _loadGate();
  }

  Future<void> _loadGate() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    var seen = prefs.getBool(startupCloudLoginPromptSeenKey) == true;
    var session = ref.read(cloudSessionProvider);
    if (!session.loaded) {
      // Avoid treating a still-restoring session as logged-out first launch.
      for (var i = 0; i < 40 && mounted && !session.loaded; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
        session = ref.read(cloudSessionProvider);
      }
    }
    if (!mounted) return;
    if (session.loggedIn && !seen) {
      await prefs.setBool(startupCloudLoginPromptSeenKey, true);
      seen = true;
    }
    if (!mounted) return;
    setState(() => _showLogin = !seen && !session.loggedIn);
    if (_showLogin == false) widget.onReady?.call();
  }

  Future<void> _finish({required bool completed}) async {
    if (completed) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(startupCloudLoginPromptSeenKey, true);
    }
    if (!mounted) return;
    setState(() => _showLogin = false);
    widget.onReady?.call();
  }

  @override
  Widget build(BuildContext context) {
    if (_showLogin == true) {
      // StartupCloudLoginPrompt sits in CupertinoApp.router's builder (above
      // Router/Navigator/Overlay). Provide a local Navigator+Overlay so
      // CupertinoTextField selection/editing and KoyzePopupMenuButton work.
      return HeroControllerScope.none(
        child: Navigator(
          key: _loginNavigatorKey,
          onGenerateRoute: (_) => PageRouteBuilder<void>(
            transitionDuration: Duration.zero,
            reverseTransitionDuration: Duration.zero,
            pageBuilder: (_, _, _) => _StartupCloudLoginPage(
              onDone: () => _finish(completed: true),
            ),
          ),
        ),
      );
    }
    return widget.child;
  }
}

class _StartupCloudLoginPage extends ConsumerStatefulWidget {
  const _StartupCloudLoginPage({required this.onDone});

  final Future<void> Function() onDone;

  @override
  ConsumerState<_StartupCloudLoginPage> createState() =>
      _StartupCloudLoginPageState();
}

class _StartupCloudLoginPageState
    extends ConsumerState<_StartupCloudLoginPage> {
  late String _server = ref.read(cloudSessionProvider).baseUrl ?? '';
  final _userCtrl = TextEditingController();
  final _passCtrl = TextEditingController();
  final _userFocus = FocusNode();
  final _passFocus = FocusNode();
  bool _register = false;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _userCtrl.dispose();
    _passCtrl.dispose();
    _userFocus.dispose();
    _passFocus.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final server = _server;
    final username = _userCtrl.text.trim();
    if (server.isEmpty || username.isEmpty || _passCtrl.text.isEmpty) {
      setState(() => _error = S.of(context).fillServerLogin);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final session = ref.read(cloudSessionProvider.notifier);
      await session.setBaseUrl(server);
      final ok = _register
          ? await session.register(username, _passCtrl.text)
          : await session.login(username, _passCtrl.text);
      if (!mounted) return;
      if (ok) {
        await widget.onDone();
      } else {
        setState(
          () => _error =
              ref.read(cloudSessionProvider).error ?? S.of(context).loginFailed,
        );
      }
    } on ArgumentError {
      if (mounted) setState(() => _error = S.of(context).httpsRequired);
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final accent = AppColors.accentOf(context);
    final onAccent = AppColors.onAccentOf(context);
    return CupertinoPageScaffold(
      backgroundColor: AppColors.scaffold(context),
      child: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 32),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  KoyzeIcon(
                    CupertinoIcons.arrow_2_circlepath_circle,
                    color: accent,
                    size: 56,
                  ),
                  const SizedBox(height: 18),
                  Text(
                    S.of(context).welcome,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: AppColors.onScaffold(context),
                      fontSize: 26,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    S.of(context).welcomeBody,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: AppColors.mutedText(context),
                      fontSize: 14,
                      height: 1.5,
                    ),
                  ),
                  const SizedBox(height: 30),
                  SyncServerField(
                    initialAddress: _server,
                    onChanged: (value) => _server = value,
                    textInputAction: TextInputAction.next,
                    onSubmitted: _userFocus.requestFocus,
                    label: S.of(context).serverAddress,
                  ),
                  const SizedBox(height: 12),
                  _buildLabeledField(
                    label: S.of(context).username,
                    child: CupertinoTextField(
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
                      placeholder: S.of(context).syncUsernameHint,
                      placeholderStyle: TextStyle(
                        color: AppColors.mutedText(context),
                        fontSize: 12,
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 12,
                      ),
                      decoration: _fieldDecoration(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  _buildLabeledField(
                    label: S.of(context).password,
                    child: CupertinoTextField(
                      controller: _passCtrl,
                      focusNode: _passFocus,
                      textInputAction: TextInputAction.done,
                      onSubmitted: (_) {
                        if (!_busy) _submit();
                      },
                      obscureText: true,
                      enableInteractiveSelection: true,
                      contextMenuBuilder: (context, state) =>
                          CupertinoAdaptiveTextSelectionToolbar.editableText(
                            editableTextState: state,
                          ),
                      style: TextStyle(
                        color: AppColors.onScaffold(context),
                        fontSize: 14,
                      ),
                      placeholder: S.of(context).syncPasswordHint,
                      placeholderStyle: TextStyle(
                        color: AppColors.mutedText(context),
                        fontSize: 12,
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 12,
                      ),
                      decoration: _fieldDecoration(),
                    ),
                  ),
                  if (_error != null) ...[
                    const SizedBox(height: 10),
                    Text(
                      _error!,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: AppColors.error,
                        fontSize: 12,
                      ),
                    ),
                  ],
                  const SizedBox(height: 22),
                  SizedBox(
                    height: 50,
                    child: CupertinoButton.filled(
                      borderRadius: BorderRadius.circular(14),
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      onPressed: _busy ? null : _submit,
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          KoyzeIcon(
                            _register
                                ? CupertinoIcons.person_badge_plus
                                : CupertinoIcons.square_arrow_right,
                            size: 18,
                            color: onAccent,
                          ),
                          const SizedBox(width: 8),
                          Text(
                            _busy
                                ? S.of(context).pleaseWait
                                : (_register
                                      ? S.of(context).registerAndSync
                                      : S.of(context).loginAndSync),
                            style: TextStyle(color: onAccent),
                          ),
                        ],
                      ),
                    ),
                  ),
                  CupertinoButton(
                    onPressed: _busy
                        ? null
                        : () => setState(() => _register = !_register),
                    child: Text(
                      _register
                          ? S.of(context).backToLogin
                          : S.of(context).needAccount,
                    ),
                  ),
                  const SizedBox(height: 6),
                  CupertinoButton(
                    onPressed: _busy ? null : () => widget.onDone(),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        KoyzeIcon(
                          CupertinoIcons.forward_end_fill,
                          size: 16,
                          color: AppColors.mutedText(context),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          S.of(context).skipStep,
                          style: TextStyle(
                            color: AppColors.mutedText(context),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    S.of(context).skipStepHint,
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      color: AppColors.mutedText(context),
                      fontSize: 11,
                      height: 1.4,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildLabeledField({required String label, required Widget child}) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          label,
          style: TextStyle(
            color: AppColors.mutedText(context),
            fontSize: 12,
            fontWeight: FontWeight.w500,
          ),
        ),
        const SizedBox(height: 6),
        child,
      ],
    );
  }

  BoxDecoration _fieldDecoration() {
    return BoxDecoration(
      color: AppColors.fill(context),
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: AppColors.cardBorder(context)),
    );
  }
}
