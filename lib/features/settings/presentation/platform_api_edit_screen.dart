import 'dart:convert';

import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/music_source/platform/imported_platform_store.dart';
import '../../../core/music_source/platform/platform_api_config.dart';
import '../../../core/music_source/platform/platform_api_import.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/app_notification.dart';
import '../../../core/widgets/cupertino_kit.dart';
import '../../../core/widgets/desktop_subpage_kit.dart';
import '../../../core/widgets/gradient_bar_backgrounds.dart';
import '../../../core/widgets/koyze_page_app_bar.dart';
import '../../../core/widgets/koyze_sheet.dart';
import '../../../core/widgets/root_shell_layout.dart';
import '../../../core/widgets/tv_focusable.dart';
import '../../../l10n/app_strings.dart';
import 'imported_platform_provider.dart';

import 'package:koyze/core/widgets/koyze_icon.dart';
/// 编辑用户导入的配置。请求以外的映射与能力声明随原配置保留。
class PlatformApiEditScreen extends ConsumerStatefulWidget {
  const PlatformApiEditScreen({super.key, required this.platformId});

  final String platformId;

  @override
  ConsumerState<PlatformApiEditScreen> createState() =>
      _PlatformApiEditScreenState();
}

class _PlatformApiEditScreenState extends ConsumerState<PlatformApiEditScreen> {
  late final ImportedPlatform? _entry;
  PlatformApi get _current => _entry!.api;

  late final TextEditingController _name;
  late final TextEditingController _shortName;
  late final Map<String, PlatformApiCall> _calls;

  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _entry = ImportedPlatformRegistry.get(widget.platformId);
    _name = TextEditingController(text: _entry?.api.name);
    _shortName = TextEditingController(text: _entry?.api.shortName);
    _calls = {for (final call in _entry?.api.calls ?? const <PlatformApiCall>[]) call.id: call};
  }

  @override
  void dispose() {
    _name.dispose();
    _shortName.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final configurations = ref.watch(importedPlatformsProvider);
    final canEdit = _entry != null && configurations.contains(_entry);
    if (DesktopShellScope.isDesktopOf(context)) {
      return DesktopSubpageScaffold(
        title: s.platformApiEdit,
        subtitle: canEdit ? _current.name : null,
        maxWidth: 1180,
        actions: [
          if (canEdit)
            DesktopActionButton(
              icon: CupertinoIcons.checkmark,
              label: s.save,
              primary: true,
              loading: _saving,
              onTap: _saving ? null : _save,
            ),
        ],
        fixedBody: !canEdit ? Center(child: Text(s.noData)) : null,
        body: !canEdit
            ? null
            : DesktopSplitWorkbench(
                breakpoint: 820,
                leftFlex: 5,
                rightFlex: 7,
                left: DesktopWorkbenchCard(
                  title: s.en ? 'Platform Identity' : '平台基本信息',
                  icon: CupertinoIcons.tag,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _HintCard(text: s.platformApiEditHint(_current.name)),
                      const SizedBox(height: 16),
                      _SectionLabel(s.platformApiEditName),
                      TvTextEntry(
                        builder: (field) => _EditField(
                          fieldKey: const ValueKey('platform-api-edit-name'),
                          controller: _name,
                          focusNode: field,
                          hint: _current.name,
                          textInputAction: TextInputAction.next,
                        ),
                      ),
                      const SizedBox(height: 12),
                      _SectionLabel(s.platformApiEditShortName),
                      TvTextEntry(
                        builder: (field) => _EditField(
                          fieldKey: const ValueKey(
                            'platform-api-edit-short-name',
                          ),
                          controller: _shortName,
                          focusNode: field,
                          hint: _current.shortName,
                          textInputAction: TextInputAction.done,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        s.platformApiEditShortNameHint,
                        style: TextStyle(
                          fontSize: 11.5,
                          color: AppColors.mutedText(context),
                        ),
                      ),
                    ],
                  ),
                ),
                right: DesktopWorkbenchCard(
                  title: s.platformApiCallsCount(_calls.length),
                  icon: CupertinoIcons.chevron_left_slash_chevron_right,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (final call in _current.calls)
                        if (_calls[call.id] case final edited?)
                          TvFocusable(
                            key: ValueKey('platform-api-edit-${call.id}'),
                            semanticLabel: edited.label,
                            borderRadius: BorderRadius.circular(12),
                            onTap: () => _editCall(call.id),
                            child: _CallRow(
                              call: edited,
                              onTap: () => _editCall(call.id),
                            ),
                          ),
                    ],
                  ),
                ),
              ),
      );
    }
    return CupertinoPageScaffold(
      backgroundColor: AppColors.scaffold(context),
      navigationBar: KoyzePageAppBar(
        title: s.platformApiEdit,
        actions: [
          if (canEdit)
            CupertinoButton(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              minimumSize: const Size(0, 36),
              onPressed: _saving ? null : _save,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  KoyzeIcon(
                    CupertinoIcons.checkmark,
                    size: 17,
                    color: AppColors.accentOf(context),
                  ),
                  const SizedBox(width: 4),
                  Text(
                    s.save,
                    style: TextStyle(
                      fontSize: 13,
                      color: AppColors.accentOf(context),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
      child: !canEdit ? Center(child: Text(s.noData)) : SafeArea(
        // 与平台接口页同一处理：底部安全区不裁掉，尾项留白自己补足，
        // 避免 home indicator 位置露出空白带。
        top: false,
        bottom: false,
        child: ListView(
          padding: EdgeInsets.fromLTRB(
            16,
            koyzeAppBarExtent(context) + 10,
            16,
            40 + MediaQuery.paddingOf(context).bottom,
          ),
          children: [
            _HintCard(text: s.platformApiEditHint(_current.name)),
            const SizedBox(height: 16),
            _SectionLabel(s.platformApiEditName),
            _EditField(
              fieldKey: const ValueKey('platform-api-edit-name'),
              controller: _name,
              hint: _current.name,
              textInputAction: TextInputAction.next,
            ),
            const SizedBox(height: 10),
            _SectionLabel(s.platformApiEditShortName),
            _EditField(
              fieldKey: const ValueKey('platform-api-edit-short-name'),
              controller: _shortName,
              hint: _current.shortName,
              textInputAction: TextInputAction.done,
            ),
            const SizedBox(height: 4),
            Text(
              s.platformApiEditShortNameHint,
              style: TextStyle(
                fontSize: 11.5,
                color: AppColors.mutedText(context),
              ),
            ),
            const SizedBox(height: 18),
            _SectionLabel(s.platformApiCallsCount(_calls.length)),
            for (final call in _current.calls)
              if (_calls[call.id] case final edited?)
                _CallRow(
                  key: ValueKey('platform-api-edit-${call.id}'),
                  call: edited,
                  onTap: () => _editCall(call.id),
                ),
          ],
        ),
      ),
    );
  }

  Future<void> _save() async {
    final s = S.of(context);
    final name = _name.text.trim();
    setState(() => _saving = true);
    try {
      final original = _entry!;
      final edited = parsePlatformApiMap({
        ...original.api.toJson(),
        'name': name,
        'shortName': _shortName.text.trim(),
        'calls': _calls.values.map((call) => call.toJson()).toList(),
      });
      if (jsonEncode(edited.toJson()) == jsonEncode(original.api.toJson())) {
        if (mounted) Navigator.pop(context, false);
        return;
      }
      await ref.read(importedPlatformStoreProvider).update(original, edited);
      if (!mounted) return;
      showAppNotification(
        s.platformApiEditSaveDone(name),
        type: AppNotificationType.success,
      );
      Navigator.pop(context, true);
    } catch (error) {
      if (!mounted) return;
      setState(() => _saving = false);
      showAppNotification(
        s.platformApiEditSaveFailed(_reasonOf(error)),
        type: AppNotificationType.error,
      );
    }
  }

  void _editCall(String id) {
    final call = _calls[id];
    if (call == null) return;
    showKoyzeSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _CallEditorSheet(
        call: call,
        baseUrl: _current.baseUrl,
        onSave: (edited) => setState(() => _calls[id] = edited),
      ),
    );
  }

  static String _reasonOf(Object error) {
    if (error is PlatformApiImportException) return error.message;
    return '$error';
  }
}

class _CallEditorSheet extends StatefulWidget {
  const _CallEditorSheet({
    required this.call,
    required this.baseUrl,
    required this.onSave,
  });

  final PlatformApiCall call;
  final String baseUrl;
  final ValueChanged<PlatformApiCall> onSave;

  @override
  State<_CallEditorSheet> createState() => _CallEditorSheetState();
}

class _CallEditorSheetState extends State<_CallEditorSheet> {
  late final TextEditingController _label;
  late final TextEditingController _url;
  late final TextEditingController _query;
  late final TextEditingController _body;
  late final TextEditingController _headers;
  late final TextEditingController _timeout;
  late PlatformApiMethod _method;
  String _error = '';

  PlatformApiCall get _call => widget.call;

  @override
  void initState() {
    super.initState();
    _method = _call.method;
    _label = TextEditingController(text: _call.label);
    _url = TextEditingController(text: _call.url);
    _query = TextEditingController(text: _prettyJson(_call.query));
    _body = TextEditingController(text: _prettyJson(_call.body));
    _headers = TextEditingController(text: _prettyJson(_call.headers));
    _timeout = TextEditingController(text: '${_call.timeoutSeconds}');
  }

  @override
  void dispose() {
    _label.dispose();
    _url.dispose();
    _query.dispose();
    _body.dispose();
    _headers.dispose();
    _timeout.dispose();
    super.dispose();
  }

  void _submit() {
    final s = S.of(context);
    try {
      final edited = parsePlatformApiCall({
        ..._call.toJson(),
        'label': _label.text.trim(),
        'method': _method.name.toUpperCase(),
        'url': _url.text.trim(),
        'query': _parseJsonObject(_query.text, s.platformApiEditQuery),
        if (_call.hasBody) 'body': _parseJsonObject(_body.text, s.platformApiEditBody),
        'headers': _parseHeaderMap(
          _headers.text,
          s.platformApiEditHeaders,
          s.platformApiEditInvalidJson(s.platformApiEditHeaders),
        ),
        'timeoutSeconds': int.tryParse(_timeout.text.trim()) ?? 0,
      }, baseUrl: widget.baseUrl);
      widget.onSave(edited);
      Navigator.pop(context);
    } on _FieldError catch (error) {
      setState(() => _error = error.message);
    } on PlatformApiImportException catch (error) {
      setState(() => _error = error.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 8, 4, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      s.platformApiEditOpenCall,
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: AppColors.onScaffold(context),
                      ),
                    ),
                  ),
                  Text(
                    _call.id,
                    style: TextStyle(
                      fontSize: 11,
                      fontFamily: 'monospace',
                      color: AppColors.mutedText(context),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 10),
            _SectionLabel(s.platformApiEditCallName),
            _EditField(
              fieldKey: const ValueKey('platform-api-call-label'),
              controller: _label,
              hint: _call.label,
              textInputAction: TextInputAction.next,
            ),
            const SizedBox(height: 12),
            _SectionLabel(s.platformApiEditMethod),
            Row(
              children: [
                for (final option in PlatformApiMethod.values) ...[
                  CupertinoPillChip(
                    label: Text(
                      option == PlatformApiMethod.get ? 'GET' : 'POST',
                    ),
                    selected: _method == option,
                    onTap: () => setState(() => _method = option),
                  ),
                  const SizedBox(width: 8),
                ],
              ],
            ),
            const SizedBox(height: 12),
            _SectionLabel(s.platformApiEditUrl),
            _EditField(
              fieldKey: const ValueKey('platform-api-call-url'),
              controller: _url,
              hint: 'https://...',
              monospace: true,
              maxLines: 2,
              minLines: 1,
            ),
            const SizedBox(height: 12),
            _SectionLabel(s.platformApiEditQuery),
            _EditField(
              fieldKey: const ValueKey('platform-api-call-query'),
              controller: _query,
              monospace: true,
              minLines: 4,
              maxLines: 8,
            ),
            if (_call.hasBody) ...[
              const SizedBox(height: 12),
              _SectionLabel(s.platformApiEditBody),
              _EditField(
                fieldKey: const ValueKey('platform-api-call-body'),
                controller: _body,
                monospace: true,
                minLines: 4,
                maxLines: 8,
              ),
            ],
            const SizedBox(height: 12),
            _SectionLabel(s.platformApiEditHeaders),
            _EditField(
              fieldKey: const ValueKey('platform-api-call-headers'),
              controller: _headers,
              monospace: true,
              minLines: 3,
              maxLines: 6,
            ),
            const SizedBox(height: 12),
            _SectionLabel(s.platformApiEditTimeout),
            _EditField(
              fieldKey: const ValueKey('platform-api-call-timeout'),
              controller: _timeout,
              keyboardType: TextInputType.number,
              textInputAction: TextInputAction.done,
            ),
            if (_error.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text(
                _error,
                style: const TextStyle(
                  fontSize: 12,
                  color: AppColors.error,
                ),
              ),
            ],
            const SizedBox(height: 16),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                CupertinoButton(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 8,
                  ),
                  onPressed: () => Navigator.pop(context),
                  child: Text(
                    s.cancel,
                    style: TextStyle(color: AppColors.mutedText(context)),
                  ),
                ),
                const SizedBox(width: 8),
                CupertinoButton.filled(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 8,
                  ),
                  onPressed: _submit,
                  child: Text(s.save),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

String _prettyJson(Object? value) =>
    const JsonEncoder.withIndent('  ').convert(value ?? const {});

Map<String, Object?> _parseJsonObject(String text, String field) {
  final trimmed = text.trim();
  if (trimmed.isEmpty) return const {};
  late final Object? decoded;
  try {
    decoded = jsonDecode(trimmed);
  } on FormatException {
    throw _FieldError('「$field」不是合法的 JSON。');
  }
  if (decoded is! Map) {
    throw _FieldError('「$field」必须是 JSON 对象。');
  }
  return decoded.map((key, value) => MapEntry('$key', value));
}

Map<String, String> _parseHeaderMap(
  String text,
  String field,
  String fallback,
) {
  final parsed = _parseJsonObject(text, field);
  final result = <String, String>{};
  for (final entry in parsed.entries) {
    final value = entry.value;
    if (value is! String) throw _FieldError(fallback);
    result[entry.key] = value;
  }
  return result;
}

class _FieldError implements Exception {
  const _FieldError(this.message);

  final String message;
}

class _HintCard extends StatelessWidget {
  const _HintCard({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final accent = AppColors.accentOf(context);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: accent.withValues(alpha: 0.18)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          KoyzeIcon(CupertinoIcons.slider_horizontal_3, size: 18, color: accent),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                fontSize: 12.5,
                height: 1.45,
                color: AppColors.secondaryText(context),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(2, 0, 2, 6),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.4,
          color: AppColors.mutedText(context),
        ),
      ),
    );
  }
}

class _EditField extends StatelessWidget {
  const _EditField({
    required this.controller,
    this.focusNode,
    this.fieldKey,
    this.hint,
    this.monospace = false,
    this.minLines,
    this.maxLines = 1,
    this.keyboardType,
    this.textInputAction,
  });

  final TextEditingController controller;
  final FocusNode? focusNode;
  final Key? fieldKey;
  final String? hint;
  final bool monospace;
  final int? minLines;
  final int maxLines;
  final TextInputType? keyboardType;
  final TextInputAction? textInputAction;

  @override
  Widget build(BuildContext context) {
    return CupertinoTextField(
      key: fieldKey,
      controller: controller,
      focusNode: focusNode,
      keyboardType: keyboardType,
      textInputAction: textInputAction,
      minLines: minLines,
      maxLines: maxLines,
      autocorrect: false,
      enableSuggestions: false,
      placeholder: hint,
      placeholderStyle: TextStyle(color: AppColors.mutedText(context)),
      style: TextStyle(
        color: AppColors.onScaffold(context),
        fontFamily: monospace ? 'monospace' : null,
        fontSize: 13.5,
      ),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: AppColors.fill(context),
        borderRadius: BorderRadius.circular(10),
      ),
    );
  }
}

class _CallRow extends StatelessWidget {
  const _CallRow({super.key, required this.call, required this.onTap});

  final PlatformApiCall call;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      decoration: BoxDecoration(
        color: AppColors.card(context),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: AppColors.cardBorder(context).withValues(alpha: 0.75),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 11, 10, 11),
          child: Row(
            children: [
              _MethodTag(method: call.method),
              const SizedBox(width: 9),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      call.label,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                        color: AppColors.onScaffold(context),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      call.url,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 11,
                        fontFamily: 'monospace',
                        color: AppColors.mutedText(context),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              KoyzeIcon(
                CupertinoIcons.pencil,
                size: 17,
                color: AppColors.mutedText(context),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MethodTag extends StatelessWidget {
  const _MethodTag({required this.method});

  final PlatformApiMethod method;

  @override
  Widget build(BuildContext context) {
    final post = method == PlatformApiMethod.post;
    final dark = AppColors.isDark(context);
    final color = post
        ? (dark ? AppColors.warning : const Color(0xFF8A5300))
        : (dark ? AppColors.success : const Color(0xFF1B6E39));
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(5),
      ),
      child: Text(
        post ? 'POST' : 'GET',
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.4,
          color: color,
        ),
      ),
    );
  }
}
