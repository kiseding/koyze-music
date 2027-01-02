import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../../router/app_routes.dart';

import '../../../core/music_source/platform/imported_platform_store.dart';
import '../../../core/music_source/platform/platform_api_config.dart';
import '../../../core/music_source/platform/platform_api_import.dart';
import '../../../core/music_source/platform/platform_api_import_source.dart';
import '../../../core/music_source/platform/platform_api_install.dart';
import '../../../core/platform/app_clipboard.dart';
import '../../../core/platform/save_file_target.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/theme/app_tokens.dart';
import '../../../core/theme/platform_colors.dart';
import '../../../core/widgets/app_notification.dart';
import '../../../core/widgets/auto_text_input.dart';
import '../../../core/widgets/cupertino_kit.dart';
import '../../../core/widgets/desktop_subpage_kit.dart';
import '../../../core/widgets/fx_icon_button.dart';
import '../../../core/widgets/gradient_bar_backgrounds.dart';
import '../../../core/widgets/koyze_menu.dart';
import '../../../core/widgets/koyze_modal.dart';
import '../../../core/widgets/koyze_page_app_bar.dart';
import '../../../core/widgets/koyze_sheet.dart';
import '../../../core/widgets/platform_icon.dart';
import '../../../core/widgets/loading_widget.dart';
import '../../../core/widgets/root_shell_layout.dart';
import '../../../l10n/app_strings.dart';
import '../../search/presentation/search_provider.dart';
import 'imported_platform_provider.dart';
import 'settings_provider.dart';

import 'package:koyze/core/widgets/koyze_icon.dart';
/// 查看、编辑、替换或删除用户导入的平台配置。
class PlatformApiScreen extends ConsumerStatefulWidget {
  const PlatformApiScreen({super.key, this.apis});

  /// 测试可以传入固定集合；正常运行时读取导入平台注册表。
  final List<PlatformApi>? apis;

  @override
  ConsumerState<PlatformApiScreen> createState() => _PlatformApiScreenState();
}

class _PlatformApiScreenState extends ConsumerState<PlatformApiScreen> {
  String? _selectedId;
  final Set<String> _expanded = <String>{};

  /// 正在按原链接重新下载配置的平台 id（「更新」按钮的转圈状态）。
  String? _updatingPlatformId;

  bool _refreshing = false;

  bool get _fetching => _refreshing || _updatingPlatformId != null;

  List<PlatformApi> _apisOf(List<ImportedPlatform> imported) {
    final injected = widget.apis;
    if (injected != null) return injected;
    // 应用不内置任何平台，这里只列出用户导入的配置。
    return [for (final item in imported) item.api];
  }

  PlatformApi _currentOf(List<PlatformApi> apis) {
    for (final api in apis) {
      if (api.platformId == _selectedId) return api;
    }
    return apis.first;
  }

  static ImportedPlatform? _importedOf(
    List<ImportedPlatform> imported,
    String platformId,
  ) {
    for (final item in imported) {
      if (item.id == platformId) return item;
    }
    return null;
  }

  Future<void> _copy(String text) async {
    await setClipboardText(text);
    if (!mounted) return;
    showAppNotification(
      S.of(context).platformApiCopied,
      type: AppNotificationType.success,
    );
  }

  /// 把当前平台的配置导出成 JSON 文件。
  ///
  /// 取代原来的「复制全部」：配置动辄几十 KB，复制进剪切板再转发容易被
  /// 聊天软件截断或改格式；落盘成文件才能原样分享，「导入」侧读回的是
  /// 同一份结构。导出文案复用通用的 sourceExported/sourceExportFailed。
  Future<void> _exportAsJson(PlatformApi api) async {
    final s = S.of(context);
    final fileName = 'koyze_platform_${api.platformId}.json';
    try {
      final bytes = Uint8List.fromList(utf8.encode(api.toPrettyJson()));
      final savedPath = await FilePicker.saveFile(
        dialogTitle: s.platformApiExportJson,
        fileName: fileName,
        type: FileType.custom,
        allowedExtensions: const ['json'],
        // 移动端（含鸿蒙）的 saveFile 由原生侧落盘，字节必须一起传；
        // 桌面端只返回路径，内容要自己写。判据见 save_file_target.dart。
        bytes: saveFileNeedsBytes ? bytes : null,
      );
      if (savedPath == null) return;
      if (callerWritesSavedFile) {
        await File(savedPath).writeAsBytes(bytes);
      }
      if (!mounted) return;
      showAppNotification(
        s.sourceExported(fileName),
        type: AppNotificationType.success,
      );
    } catch (error) {
      if (!mounted) return;
      showAppNotification(
        s.sourceExportFailed('$error'),
        type: AppNotificationType.error,
      );
    }
  }

  /// 解析 + 校验，失败时弹提示并返回 null。
  ///
  /// 与落盘拆成两步，是为了让「链接导入」在解析失败（比如换 API 时贴了别家
  /// 的配置）时能把输入框留在原地——用户不用重新打开弹窗、重新粘一遍链接。
  List<PlatformApi>? _parseForImport(String json, String? expectedPlatformId) {
    final s = S.of(context);
    try {
      final parsed = parsePlatformApisForImport(json);
      requireMatchingPlatform(parsed, expectedPlatformId);
      return parsed;
    } catch (error) {
      showAppNotification(
        s.platformApiImportFailed(_reasonOf(error)),
        type: AppNotificationType.error,
      );
      return null;
    }
  }

  /// 文件导入和链接导入共用同一个勾选窗口。
  Future<PlatformApiInstallBundle?> _installWithConfirm(
    String json, {
    required String source,
    String origin = '',
    String url = '',
    String? expectedPlatformId,
  }) async {
    final parsed = _parseForImport(json, expectedPlatformId);
    if (parsed == null) return null;
    return _commitImport(
      json,
      parsed,
      source: source,
      origin: origin,
      url: url,
      expectedPlatformId: expectedPlatformId,
    );
  }

  /// 勾选 + 落盘。解析已经由 [_parseForImport] 做过。
  Future<PlatformApiInstallBundle?> _commitImport(
    String json,
    List<PlatformApi> parsed, {
    required String source,
    String origin = '',
    String url = '',
    String? expectedPlatformId,
    bool preferNew = false,
  }) async {
    // 「换 API」只有目标平台一个，不弹勾选——入口本身已经把范围说到那一
    // 个平台了，再让用户勾一次只是重复确认。
    final List<String>? selected;
    if (expectedPlatformId != null) {
      selected = [parsed.single.platformId];
    } else {
      if (!mounted) return null;
      selected = await _confirmPlatforms(parsed, preferNew: preferNew);
      if (selected == null || selected.isEmpty) return null;
    }
    if (!mounted) return null;
    return installPlatformApisJson(
      json,
      importedStore: ref.read(importedPlatformStoreProvider),
      source: source,
      origin: origin,
      url: url,
      expectedPlatformId: expectedPlatformId,
      platformIds: selected,
    );
  }

  /// 导入前的居中确认弹窗：逐平台勾选并可用拖动排序。
  ///
  /// 返回 null 表示用户取消；否则返回勾选平台 id 的**有序**列表——这个顺序
  /// 会写进导入平台表，搜索来源与榜单平台都按它排列。平台已经在导入表里时
  /// 在平台名右侧额外标注「替换现有」，避免用户以为会多装一份。
  Future<List<String>?> _confirmPlatforms(
    List<PlatformApi> apis, {
    required bool preferNew,
  }) {
    final s = S.of(context);
    final known = {
      for (final item in ImportedPlatformRegistry.platforms) item.id,
    };
    final ordered = List<PlatformApi>.of(apis);
    final picked = <String>{for (final api in apis) api.platformId};
    // 刷新时优先补装，避免覆盖已编辑的配置。全是已导入平台时仍可直接更新。
    if (preferNew && !known.containsAll(picked)) picked.removeAll(known);
    late StateSetter setDialogState;

    return showKoyzeDialog<List<String>>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, setState) {
          setDialogState = setState;
          final count = picked.length;
          return KoyzeDialog(
            backgroundColor: AppColors.dialogBg(dialogContext),
            title: Text(
              s.platformApiConfirmTitle,
              style: TextStyle(color: AppColors.onScaffold(dialogContext)),
            ),
            content: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420, maxHeight: 420),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    s.platformApiConfirmBody(apis.length),
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.5,
                      color: AppColors.mutedText(dialogContext),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    s.platformApiConfirmOrderHint,
                    style: TextStyle(
                      fontSize: 11.5,
                      height: 1.5,
                      color: AppColors.mutedText(dialogContext),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      CupertinoButton(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        minimumSize: const Size(0, 32),
                        onPressed: count == apis.length
                            ? null
                            : () => setDialogState(
                                () => picked.addAll(
                                  apis.map((e) => e.platformId),
                                ),
                              ),
                        child: Text(
                          s.platformApiConfirmAll,
                          style: const TextStyle(fontSize: 13),
                        ),
                      ),
                      CupertinoButton(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 4,
                        ),
                        minimumSize: const Size(0, 32),
                        onPressed: count == 0
                            ? null
                            : () => setDialogState(picked.clear),
                        child: Text(
                          s.platformApiConfirmNone,
                          style: const TextStyle(fontSize: 13),
                        ),
                      ),
                      const Spacer(),
                      Text(
                        s.platformApiConfirmSelected(count),
                        style: TextStyle(
                          fontSize: 12,
                          color: AppColors.mutedText(dialogContext),
                        ),
                      ),
                    ],
                  ),
                  Flexible(
                    child: ReorderableList(
                      shrinkWrap: true,
                      physics: const ClampingScrollPhysics(),
                      itemCount: ordered.length,
                      onReorderItem: (oldIndex, newIndex) {
                        setDialogState(() {
                          final moved = ordered.removeAt(oldIndex);
                          ordered.insert(newIndex, moved);
                        });
                      },
                      itemBuilder: (context, index) {
                        final api = ordered[index];
                        return _ImportPlatformTile(
                          key: ValueKey('import-platform-${api.platformId}'),
                          api: api,
                          index: index,
                          checked: picked.contains(api.platformId),
                          replaces: known.contains(api.platformId),
                          onChanged: (value) => setDialogState(() {
                            if (value) {
                              picked.add(api.platformId);
                            } else {
                              picked.remove(api.platformId);
                            }
                          }),
                        );
                      },
                    ),
                  ),
                  if (count == 0) ...[
                    const SizedBox(height: 8),
                    Text(
                      s.platformApiConfirmEmpty,
                      style: const TextStyle(
                        fontSize: 12,
                        color: AppColors.error,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              CupertinoButton(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 8,
                ),
                onPressed: () => Navigator.pop(dialogContext),
                child: Text(
                  s.cancel,
                  style: TextStyle(color: AppColors.mutedText(dialogContext)),
                ),
              ),
              CupertinoButton.filled(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                onPressed: count == 0
                    ? null
                    : () => Navigator.pop(dialogContext, [
                        for (final api in ordered)
                          if (picked.contains(api.platformId)) api.platformId,
                      ]),
                child: Text(s.platformApiConfirmAction(count)),
              ),
            ],
          );
        },
      ),
    );
  }

  Future<void> _afterInstall(PlatformApiInstallBundle bundle) async {
    final s = S.of(context);
    final item = bundle.last;
    _selectInstalled(item.platformId);
    final message = !bundle.isSingle
        ? s.platformApiImportMany(bundle.count)
        : item.replaced
        ? s.platformApiImportUpdated(item.name)
        : s.platformApiImportOk(item.name);
    // 仅替换已有接口时保留原来的成功提示。一次补装多个平台也只询问一次。
    if (bundle.updatedCount == bundle.count) {
      showAppNotification(message, type: AppNotificationType.success);
      return;
    }
    if (ModalRoute.of(context)?.isCurrent != true) return;
    final openSources = await showKoyzeDialog<bool>(
      context: context,
      builder: (dialogContext) => KoyzeDialog(
        scrollable: true,
        title: Text(message),
        content: Text(s.platformApiSourcePrompt),
        actions: [
          CupertinoButton(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(s.platformApiSourceLater),
          ),
          CupertinoButton.filled(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(s.platformApiOpenSources),
          ),
        ],
      ),
    );
    if (!mounted || openSources != true) return;
    if (ModalRoute.of(context)?.isCurrent != true) return;
    await context.push<void>(AppRoutes.customSource);
  }

  void _selectInstalled(String id) {
    setState(() {
      _selectedId = id;
      _expanded.clear();
    });
  }

  Future<String> _fetchSavedLink(String url, ImportedPlatform? target) async {
    setState(() {
      _refreshing = target == null;
      _updatingPlatformId = target?.id;
    });
    try {
      return await ref.read(platformApiImportSourceProvider).fetch(url);
    } finally {
      if (mounted) {
        setState(() {
          _refreshing = false;
          _updatingPlatformId = null;
        });
      }
    }
  }

  /// 标题栏重新打开整份配置；平台卡的「更新」只替换点选的平台。
  Future<void> _loadSavedLink(String url, {ImportedPlatform? target}) async {
    if (_fetching) return;
    final s = S.of(context);
    try {
      final json = await _fetchSavedLink(url, target);
      if (!mounted || ModalRoute.of(context)?.isCurrent == false) return;
      final parsed = _parseForImport(json, null);
      if (parsed == null) return;
      if (target != null) {
        final next = parsed
            .where((api) => api.platformId == target.id)
            .firstOrNull;
        if (next != null) {
          // 保留原始合集链接，后续仍能从标题栏补装其他平台。
          await ref.read(importedPlatformStoreProvider).update(target, next);
          if (!mounted) return;
          final name = next.shortName.isEmpty ? next.name : next.shortName;
          _selectInstalled(target.id);
          showAppNotification(
            s.platformApiImportUpdated(name),
            type: AppNotificationType.success,
          );
          return;
        }
      }
      final outcome = await _commitImport(
        json,
        parsed,
        source: 'link',
        origin: Uri.parse(url).host,
        url: url,
        preferNew: target == null,
      );
      if (!mounted || outcome == null) return;
      await _afterInstall(outcome);
    } catch (error) {
      if (!mounted) return;
      showAppNotification(
        s.platformApiImportFailed(_reasonOf(error)),
        type: AppNotificationType.error,
      );
    }
  }

  Widget _refreshButton(List<ImportedPlatform> imported) {
    final s = S.of(context);
    final links = <String, List<String>>{};
    for (final item in imported) {
      final url = item.importUrl.trim();
      if (url.isEmpty) continue;
      final api = item.api;
      (links[url] ??= []).add(api.shortName.isEmpty ? api.name : api.shortName);
    }
    const icon = KoyzeIcon(CupertinoIcons.refresh);
    if (links.length > 1 && !_refreshing) {
      return KoyzePopupMenuButton<String>(
        icon: icon,
        tooltip: s.platformApiRefresh,
        enabled: !_fetching,
        constraints: const BoxConstraints(minWidth: 264),
        itemBuilder: (context) => [
          for (final entry in links.entries) _linkMenuItem(context, entry),
        ],
        onSelected: _loadSavedLink,
      );
    }
    return FxIconButton(
      icon: _refreshing
          ? SizedBox.square(
              dimension: 19,
              child: AppLoadingIndicator(
                strokeWidth: 2,
                color: AppColors.accentOf(context),
              ),
            )
          : icon,
      tooltip: s.platformApiRefresh,
      onPressed: _fetching
          ? null
          : () {
              if (links.isEmpty) {
                showAppNotification(s.platformApiRefreshNoLinks);
                return;
              }
              _loadSavedLink(links.keys.single);
            },
    );
  }

  PopupMenuItem<String> _linkMenuItem(
    BuildContext context,
    MapEntry<String, List<String>> entry,
  ) {
    // 展示解码后的文件名，查询参数只用于请求。域名和平台名用于区分同名配置。
    final uri = Uri.tryParse(entry.key);
    final host = uri?.host ?? '';
    String? fileName;
    try {
      fileName = uri?.pathSegments.where((part) => part.isNotEmpty).lastOrNull;
    } on FormatException {
      // 非 UTF-8 路径也可以按域名识别。
    }
    final names = entry.value.join(S.of(context).en ? ', ' : '、');
    return PopupMenuItem<String>(
      value: entry.key,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            fileName ?? (host.isEmpty ? names : host),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 2),
          Text(
            fileName == null ? names : '$host · $names',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 12, color: AppColors.mutedText(context)),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final imported = widget.apis == null
        ? ref.watch(importedPlatformsProvider)
        : const <ImportedPlatform>[];
    final apis = _apisOf(imported);
    if (DesktopShellScope.isDesktopOf(context)) {
      return _buildDesktopView(context, s, imported, apis);
    }
    if (apis.isEmpty) {
      // 零内置：用户还没导入任何平台配置。给出空状态和导入入口。
      return CupertinoPageScaffold(
        backgroundColor: AppColors.scaffold(context),
        navigationBar: KoyzePageAppBar(title: s.platformApis, centerTitle: false),
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const KoyzeIcon(CupertinoIcons.cube, size: 48),
                const SizedBox(height: 16),
                Text(
                  s.en ? 'No platform imported' : '还没有导入平台',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w600,
                    color: AppColors.onScaffold(context),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  s.en
                      ? 'Import a platform API configuration to search and browse charts. One file can bundle several platforms.'
                      : '导入平台接口配置后即可搜索与查看榜单，一份配置可带多个平台。',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: AppColors.secondaryText(context)),
                ),
                if (widget.apis == null) ...[
                  const SizedBox(height: 20),
                  CupertinoButton.filled(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 10,
                    ),
                    onPressed: _showImportSheet,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const KoyzeIcon(CupertinoIcons.add, size: 18),
                        const SizedBox(width: 6),
                        Text(s.platformApiImport),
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
    final api = _currentOf(apis);
    final importedEntry = _importedOf(imported, api.platformId);
    // 平台全部来自导入配置：每个平台都能用文件或链接重新导入同 id 的配置。
    final editable = widget.apis == null && importedEntry != null;
    return CupertinoPageScaffold(
      backgroundColor: AppColors.scaffold(context),
      navigationBar: KoyzePageAppBar(
        title: s.platformApis,
        centerTitle: false,
        actions: [
          if (widget.apis == null)
            FxIconButton(
              icon: const KoyzeIcon(CupertinoIcons.add),
              tooltip: s.platformApiImport,
              onPressed: _showImportSheet,
            ),
          if (imported.isNotEmpty) _refreshButton(imported),
        ],
      ),
      child: SafeArea(
        // 底部不裁：列表画到屏幕下缘，尾项下方的留白由列表自己补系统
        // 安全区高度。让 SafeArea 截断会在 home indicator 处留下一条
        // 没有内容的底色带，滑到底时看起来像被空白挡住。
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
            _PlatformChips(
              apis: apis,
              selected: apis.indexOf(api),
              onSelected: (index) => setState(() {
                _selectedId = apis[index].platformId;
                _expanded.clear();
              }),
            ),
            const SizedBox(height: 14),
            _PlatformSummary(
              api: api,
              imported: importedEntry,
              // 导入平台可用文件或链接整份换掉自己的接口。
              onReplace: editable ? () => _showImportSheet(target: api) : null,
              // 链接导入或配置里声明了 configUrl 的平台记着更新地址，
              // 可以一键「更新」。
              onUpdate:
                  !_fetching &&
                      importedEntry != null &&
                      importedEntry.url.isNotEmpty
                  ? () =>
                        _loadSavedLink(importedEntry.url, target: importedEntry)
                  : null,
              updating: _updatingPlatformId == api.platformId,
              onExport: () => _exportAsJson(api),
              onEdit: editable
                  ? () => context.push(
                      AppRoutes.platformApiEditUri(api.platformId),
                    )
                  : null,
              onDelete: importedEntry != null
                  ? () => _confirmDelete(importedEntry)
                  : null,
            ),
            const SizedBox(height: 18),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2),
              child: Row(
                children: [
                  Text(
                    s.platformApiCallsSection,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      letterSpacing: 1.4,
                      color: AppColors.mutedText(context),
                    ),
                  ),
                  const Spacer(),
                  Text(
                    s.platformApiCallsCount(api.calls.length),
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w500,
                      color: AppColors.mutedText(context),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 9),
            for (final call in api.calls)
              _ApiCallCard(
                key: ValueKey('platform-api-${api.platformId}-${call.id}'),
                api: api,
                call: call,
                expanded: _expanded.contains(call.id),
                onToggle: () => setState(() {
                  if (!_expanded.remove(call.id)) _expanded.add(call.id);
                }),
                onCopy: () => _copy(_callPayload(api, call)),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildDesktopView(
    BuildContext context,
    S s,
    List<ImportedPlatform> imported,
    List<PlatformApi> apis,
  ) {
    if (apis.isEmpty) {
      return DesktopSubpageScaffold(
        title: s.platformApis,
        actions: [
          if (widget.apis == null)
            DesktopActionButton(
              icon: CupertinoIcons.add,
              label: s.platformApiImport,
              primary: true,
              onTap: _showImportSheet,
            ),
        ],
        fixedBody: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                KoyzeIcon(
                  CupertinoIcons.cube,
                  size: 48,
                  color: AppColors.mutedText(context),
                ),
                const SizedBox(height: 16),
                Text(
                  s.en ? 'No platform imported' : '还没有导入平台',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: AppColors.onScaffold(context),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  s.en
                      ? 'Import a platform API configuration to search and browse charts. One file can bundle several platforms.'
                      : '导入平台接口配置后即可搜索与查看榜单，一份配置可带多个平台。',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 13,
                    height: 1.5,
                    color: AppColors.secondaryText(context),
                  ),
                ),
                if (widget.apis == null) ...[
                  const SizedBox(height: 20),
                  DesktopActionButton(
                    icon: CupertinoIcons.add,
                    label: s.platformApiImport,
                    primary: true,
                    onTap: _showImportSheet,
                  ),
                ],
              ],
            ),
          ),
        ),
      );
    }

    final api = _currentOf(apis);
    final importedEntry = _importedOf(imported, api.platformId);
    final editable = widget.apis == null && importedEntry != null;

    return DesktopSubpageScaffold(
      title: s.platformApis,
      maxWidth: 1280,
      badge: DesktopStatusPill(
        label: s.en ? '${apis.length} platforms' : '${apis.length} 个平台',
      ),
      actions: [
        if (imported.isNotEmpty) _refreshButton(imported),
        if (widget.apis == null)
          DesktopActionButton(
            icon: CupertinoIcons.add,
            label: s.platformApiImport,
            primary: true,
            onTap: _showImportSheet,
          ),
      ],
      body: DesktopSplitWorkbench(
        breakpoint: 840,
        leftWidth: 300,
        left: DesktopWorkbenchCard(
          title: s.en ? 'Platforms' : '已导入平台',
          icon: CupertinoIcons.cube,
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final item in apis) ...[
                Builder(
                  builder: (context) {
                    final active = item.platformId == api.platformId;
                    final brand = platformBrandColor(context, item.platformId);
                    final isDark = AppColors.isDark(context);
                    final badgeText = item.shortName.trim().isNotEmpty
                        ? item.shortName.trim().characters.first
                        : item.name.trim().characters.first;
                    return DesktopInteractiveRow(
                      semanticLabel: item.name,
                      selected: active,
                      borderRadius: 12,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 11,
                      ),
                      onTap: () => setState(() {
                        _selectedId = item.platformId;
                        _expanded.clear();
                      }),
                      child: Row(
                        children: [
                          Container(
                            width: 36,
                            height: 36,
                            decoration: BoxDecoration(
                              color: brand.withValues(
                                alpha: active
                                    ? (isDark ? 0.24 : 0.16)
                                    : (isDark ? 0.14 : 0.10),
                              ),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            alignment: Alignment.center,
                            child: item.iconUrl.isNotEmpty
                                ? PlatformIcon(url: item.iconUrl, size: 22)
                                : Text(
                                    badgeText,
                                    style: TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w800,
                                      color: brand,
                                    ),
                                  ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  item.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 14.5,
                                    fontWeight: active
                                        ? FontWeight.w700
                                        : FontWeight.w600,
                                    color: AppColors.onScaffold(context),
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  s.platformApiCallsCount(item.calls.length),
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
                          const SizedBox(width: 8),
                          KoyzeIcon(
                            CupertinoIcons.chevron_right,
                            size: 14,
                            color: active
                                ? AppColors.accentOf(context)
                                : AppColors.mutedText(context).withValues(
                                    alpha: 0.6,
                                  ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
                const SizedBox(height: 6),
              ],
            ],
          ),
        ),
        right: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _PlatformSummary(
              api: api,
              imported: importedEntry,
              onReplace: editable ? () => _showImportSheet(target: api) : null,
              onUpdate:
                  !_fetching &&
                      importedEntry != null &&
                      importedEntry.url.isNotEmpty
                  ? () =>
                        _loadSavedLink(importedEntry.url, target: importedEntry)
                  : null,
              updating: _updatingPlatformId == api.platformId,
              onExport: () => _exportAsJson(api),
              onEdit: editable
                  ? () => context.push(
                      AppRoutes.platformApiEditUri(api.platformId),
                    )
                  : null,
              onDelete: importedEntry != null
                  ? () => _confirmDelete(importedEntry)
                  : null,
            ),
            const SizedBox(height: 16),
            DesktopWorkbenchCard(
              title: s.platformApiCallsSection,
              subtitle: s.platformApiCallsCount(api.calls.length),
              icon: CupertinoIcons.chevron_left_slash_chevron_right,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (final call in api.calls)
                    _ApiCallCard(
                      key: ValueKey('platform-api-${api.platformId}-${call.id}'),
                      api: api,
                      call: call,
                      expanded: _expanded.contains(call.id),
                      onToggle: () => setState(() {
                        if (!_expanded.remove(call.id)) _expanded.add(call.id);
                      }),
                      onCopy: () => _copy(_callPayload(api, call)),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // 导入与删除
  // ---------------------------------------------------------------------------

  /// [target] 非空时是「换掉这个内置平台的 API」：入口文案、标题与校验都
  /// 收窄到这个平台，选到别的平台的配置会直接拒绝。
  void _showImportSheet({PlatformApi? target}) {
    final s = S.of(context);
    final scoped = target != null;
    showKoyzeSheet<void>(
      context: context,
      builder: (sheetContext) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 8, 4, 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        scoped
                            ? s.platformApiReplaceTitle(target.name)
                            : s.platformApiImport,
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                          color: AppColors.onScaffold(sheetContext),
                        ),
                      ),
                      if (!scoped) ...[
                        const SizedBox(height: 4),
                        Text(
                          s.platformApiImportBundleHint,
                          style: const TextStyle(
                            fontSize: 12,
                            color: AppColors.textSecondary,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                _ImportOption(
                  icon: CupertinoIcons.doc_fill,
                  title: scoped
                      ? s.platformApiReplaceFromFile
                      : s.platformApiImportFile,
                  subtitle: scoped
                      ? s.platformApiReplaceHint(target.shortName)
                      : s.platformApiImportFileHint,
                  onTap: () {
                    Navigator.pop(sheetContext);
                    _pickFile(expectedPlatformId: target?.platformId);
                  },
                ),
                const SizedBox(height: 8),
                _ImportOption(
                  icon: CupertinoIcons.link,
                  title: scoped
                      ? s.platformApiReplaceFromLink
                      : s.platformApiImportLink,
                  subtitle: scoped
                      ? s.platformApiReplaceHint(target.shortName)
                      : s.platformApiImportLinkHint,
                  onTap: () {
                    Navigator.pop(sheetContext);
                    _showLinkDialog(
                      expectedPlatformId: target?.platformId,
                      title: scoped ? s.platformApiReplaceFromLink : null,
                      hint: scoped
                          ? s.platformApiReplaceHint(target.shortName)
                          : null,
                    );
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _pickFile({String? expectedPlatformId}) async {
    final s = S.of(context);
    try {
      final result = await FilePicker.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['json'],
        withData: true,
      );
      if (result == null || result.files.isEmpty) return;
      final file = result.files.single;
      final json = await _readJsonFile(file);
      final outcome = await _installWithConfirm(
        json,
        source: 'file',
        origin: file.name,
        expectedPlatformId: expectedPlatformId,
      );
      if (!mounted || outcome == null) return;
      await _afterInstall(outcome);
    } catch (error) {
      if (!mounted) return;
      showAppNotification(
        s.platformApiImportFailed(_reasonOf(error)),
        type: AppNotificationType.error,
      );
    }
  }

  static Future<String> _readJsonFile(PlatformFile file) async {
    var bytes = file.bytes;
    if (bytes == null && file.path != null && file.path!.isNotEmpty) {
      bytes = await File(file.path!).readAsBytes();
    }
    if (bytes == null) {
      throw const PlatformApiImportException('读不到文件内容。');
    }
    if (bytes.length > maxPlatformImportBytes) {
      throw const PlatformApiImportException('文件超过 512 KiB，拒绝导入。');
    }
    // 去掉 UTF-8 BOM：带 BOM 的 JSON 在某些解码器上会连第一个键都读不出来。
    final start =
        bytes.length >= 3 &&
            bytes[0] == 0xEF &&
            bytes[1] == 0xBB &&
            bytes[2] == 0xBF
        ? 3
        : 0;
    return utf8.decode(bytes.sublist(start), allowMalformed: false);
  }

  void _showLinkDialog({
    String? expectedPlatformId,
    String? title,
    String? hint,
  }) {
    final s = S.of(context);
    final controller = TextEditingController();
    var loading = false;
    var keyboardRequested = false;
    final focus = FocusNode();

    showKoyzeDialog<void>(
      context: context,
      builder: (dialogContext) {
        if (!keyboardRequested) {
          keyboardRequested = true;
          requestTextInput(focus);
        }
        return StatefulBuilder(
          builder: (dialogContext, setDialogState) {
            Future<void> submit() async {
              final url = controller.text.trim();
              final uri = Uri.tryParse(url);
              if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) {
                showAppNotification(
                  s.platformApiImportLinkInvalid,
                  type: AppNotificationType.error,
                );
                return;
              }
              setDialogState(() => loading = true);
              try {
                final json = await ref
                    .read(platformApiImportSourceProvider)
                    .fetch(url);
                if (!dialogContext.mounted || !mounted) return;
                // 先解析校验，再关输入框：配置不对（比如换 API 时贴了别家
                // 的平台）时输入框留在原地，用户改一下就能重试。
                final parsed = _parseForImport(json, expectedPlatformId);
                if (!dialogContext.mounted) return;
                if (parsed == null) {
                  setDialogState(() => loading = false);
                  return;
                }
                // 校验通过才关链接输入框、再弹确认窗：两层弹窗叠在一起，用
                // 户既看不清勾选列表，取消之后也分不清回到了哪里。
                focus.unfocus();
                Navigator.pop(dialogContext);
                final outcome = await _commitImport(
                  json,
                  parsed,
                  source: 'link',
                  origin: uri.host,
                  url: url,
                  expectedPlatformId: expectedPlatformId,
                );
                if (!mounted || outcome == null) return;
                await _afterInstall(outcome);
              } catch (error) {
                if (!dialogContext.mounted) return;
                setDialogState(() => loading = false);
                showAppNotification(
                  s.platformApiImportFailed(_reasonOf(error)),
                  type: AppNotificationType.error,
                );
              }
            }

            return KoyzeDialog(
              backgroundColor: AppColors.dialogBg(dialogContext),
              title: Text(
                title ?? s.platformApiImportLink,
                style: TextStyle(color: AppColors.onScaffold(dialogContext)),
              ),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    hint ?? s.platformApiImportLinkHint,
                    style: TextStyle(
                      color: AppColors.mutedText(dialogContext),
                      fontSize: 12,
                    ),
                  ),
                  const SizedBox(height: 12),
                  CupertinoTextField(
                    controller: controller,
                    focusNode: focus,
                    keyboardType: desktopSafeKeyboardType(TextInputType.url),
                    textInputAction: TextInputAction.done,
                    autocorrect: false,
                    onSubmitted: (_) => loading ? null : submit(),
                    placeholder: 'https://...',
                    placeholderStyle: TextStyle(
                      color: AppColors.mutedText(dialogContext),
                    ),
                    style: TextStyle(
                      color: AppColors.onScaffold(dialogContext),
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.fill2(dialogContext),
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                  if (loading) ...[
                    const SizedBox(height: 16),
                    Center(
                      child: SizedBox(
                        width: 20,
                        height: 20,
                        child: AppLoadingIndicator(
                          strokeWidth: 2,
                          color: AppColors.accentOf(dialogContext),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              actions: [
                CupertinoButton(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  onPressed: loading
                      ? null
                      : () => Navigator.pop(dialogContext),
                  child: Text(
                    s.cancel,
                    style: TextStyle(color: AppColors.mutedText(dialogContext)),
                  ),
                ),
                CupertinoButton(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  onPressed: loading
                      ? null
                      : () async {
                          final clipboard = await readClipboard();
                          if (!dialogContext.mounted) return;
                          if (clipboard.status ==
                              ClipboardReadStatus.cancelled) {
                            return;
                          }
                          if (clipboard.status == ClipboardReadStatus.denied) {
                            showAppNotification(
                              s.clipboardPermissionDenied,
                              type: AppNotificationType.error,
                            );
                            return;
                          }
                          final url = clipboard.text?.trim() ?? '';
                          if (url.isEmpty) {
                            showAppNotification(
                              s.clipboardEmpty,
                              type: AppNotificationType.error,
                            );
                            return;
                          }
                          controller.text = url;
                        },
                  child: Text(s.clipboard),
                ),
                CupertinoButton.filled(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 16,
                    vertical: 8,
                  ),
                  onPressed: loading ? null : submit,
                  child: Text(
                    title == null ? s.importAction : s.platformApiReplaceAction,
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Future<void> _confirmDelete(ImportedPlatform entry) async {
    final s = S.of(context);
    final confirmed = await showKoyzeDialog<bool>(
      context: context,
      builder: (dialogContext) => KoyzeDialog(
        title: Text(s.platformApiDelete),
        content: Text(s.platformApiDeleteConfirm(entry.api.name)),
        actions: [
          CupertinoButton(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(s.cancel),
          ),
          CupertinoButton(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            color: AppColors.error,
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
    try {
      await ref.read(importedPlatformsProvider.notifier).remove(entry.id);
      if (!mounted) return;
      // 删除当前搜索来源后回到全网。
      if (ref.read(defaultSearchPlatformProvider) == entry.id) {
        await ref
            .read(defaultSearchPlatformProvider.notifier)
            .setPlatform('all');
      }
      if (ref.read(selectedSourceIdProvider) == entry.id) {
        ref.read(selectedSourceIdProvider.notifier).state = 'all';
      }
      if (!mounted) return;
      setState(() {
        _selectedId = null;
        _expanded.clear();
      });
      showAppNotification(
        s.platformApiDeleteDone(entry.api.name),
        type: AppNotificationType.success,
      );
    } catch (error) {
      if (!mounted) return;
      showAppNotification(
        s.platformApiDeleteFailed(_reasonOf(error)),
        type: AppNotificationType.error,
      );
    }
  }

  static String _reasonOf(Object error) {
    if (error is PlatformApiImportException) return error.message;
    if (error is PlatformApiRemoteImportException) return error.message;
    if (error is FormatException) return '文件不是有效的 UTF-8 文本。';
    return '$error';
  }

  static String _callPayload(PlatformApi api, PlatformApiCall call) {
    final example = _exampleOf(api, call);
    return const JsonEncoder.withIndent('  ').convert({
      'platform': api.platformId,
      ...call.toJson(),
      if (example != null) 'example': example.toJson(),
    });
  }
}

PlatformApiRequest? _exampleOf(PlatformApi api, PlatformApiCall call) {
  try {
    return api.resolve(call.id, const {
      'keyword': 'Example',
      'page': 1,
      'pageIndex': 0,
      'limit': 20,
      'offset': 0,
      'songId': '12345',
      'songmid': '12345',
      'albumId': '12345',
      'playlistId': '12345',
      'rankId': '12345',
    });
  } catch (_) {
    // 新增接口还没登记示例值时，页面仍然可用，只是不显示示例。
    return null;
  }
}

/// 把后续步骤写成「GET /lyric?songid={songId} → POST /detail」这样一行。
String _chainSummary(PlatformApiCall call) {
  final steps = <String>[];
  var step = call.then;
  while (step != null) {
    final method = step.method == PlatformApiMethod.post ? 'POST' : 'GET';
    steps.add('$method ${step.url}');
    step = step.then;
  }
  return steps.join('  →  ');
}

/// 导入确认弹窗里的一个平台：勾选框 + 名称 + 接口数量 + 拖动手柄。
///
/// 名称优先用短名（搜索来源里显示的那个），副标题补全名和接口数——用户
/// 要确认的正是「这个平台装进去之后搜索来源里会叫什么」。
class _ImportPlatformTile extends StatelessWidget {
  const _ImportPlatformTile({
    super.key,
    required this.api,
    required this.index,
    required this.checked,
    required this.replaces,
    required this.onChanged,
  });

  final PlatformApi api;
  final int index;
  final bool checked;
  final bool replaces;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final title = api.shortName.isEmpty ? api.name : api.shortName;
    final subtitle = [
      if (title != api.name) api.name,
      s.platformApiCallsCount(api.calls.length),
    ].join(' · ');
    return CupertinoListTile(
      onTap: () => onChanged(!checked),
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
      leading: CupertinoCheckbox(
        value: checked,
        activeColor: AppColors.accentOf(context),
        onChanged: (value) => onChanged(value ?? false),
      ),
      // 「替换现有」标注紧跟平台名：它是这个平台自身的属性，和副标题里
      // 的「全名 · 接口数」不是一回事，挤在一行里互相抢注意力。
      title: Row(
        children: [
          // 有图标先给图标：勾选前认平台靠脸，比读短名快。
          if (api.iconUrl.isNotEmpty) ...[
            PlatformIcon(url: api.iconUrl, size: 18),
            const SizedBox(width: 8),
          ],
          Flexible(
            child: Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: checked
                    ? AppColors.onScaffold(context)
                    : AppColors.mutedText(context),
              ),
            ),
          ),
          if (replaces) ...[
            const SizedBox(width: 6),
            Text(
              s.platformApiConfirmReplaces,
              style: const TextStyle(fontSize: 11, color: AppColors.warning),
            ),
          ],
        ],
      ),
      subtitle: Text(
        subtitle,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(fontSize: 11.5, color: AppColors.mutedText(context)),
      ),
      trailing: ReorderableDragStartListener(
        index: index,
        child: Padding(
          // 命中区放宽一点：图标配窄边距时手指经常擦边抓空，
          // 拖动排序变成要瞄准的苦差事。
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: KoyzeIcon(
            CupertinoIcons.line_horizontal_3,
            size: 22,
            color: AppColors.mutedText(context),
          ),
        ),
      ),
    );
  }
}

class _PlatformChips extends StatelessWidget {
  const _PlatformChips({
    required this.apis,
    required this.selected,
    required this.onSelected,
  });

  final List<PlatformApi> apis;
  final int selected;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          for (var index = 0; index < apis.length; index++) ...[
            if (index > 0) const SizedBox(width: 8),
            _PlatformChip(
              api: apis[index],
              selected: index == selected,
              onTap: () => onSelected(index),
            ),
          ],
        ],
      ),
    );
  }
}

class _PlatformChip extends StatelessWidget {
  const _PlatformChip({
    required this.api,
    required this.selected,
    required this.onTap,
  });

  final PlatformApi api;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final brand = platformBrandColor(context, api.platformId);
    final fill = platformBrandFill(api.platformId);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: selected ? fill : AppColors.card(context),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: selected
                ? fill
                : AppColors.cardBorder(context).withValues(alpha: 0.7),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            // 有图标用图标，没有才退回品牌色点。
            if (api.iconUrl.isEmpty) ...[
              Container(
                width: 7,
                height: 7,
                decoration: BoxDecoration(
                  color: selected ? CupertinoColors.white : brand,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 7),
            ] else ...[
              PlatformIcon(url: api.iconUrl, size: 16),
              const SizedBox(width: 7),
            ],
            Text(
              api.shortName,
              style: TextStyle(
                fontSize: 13,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                color: selected
                    ? CupertinoColors.white
                    : AppColors.onScaffold(context),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PlatformSummary extends StatelessWidget {
  const _PlatformSummary({
    required this.api,
    this.imported,
    this.onReplace,
    this.onUpdate,
    this.updating = false,
    this.onExport,
    this.onEdit,
    this.onDelete,
  });

  final PlatformApi api;
  final ImportedPlatform? imported;
  final VoidCallback? onReplace;
  final VoidCallback? onUpdate;
  final bool updating;
  final VoidCallback? onExport;
  final VoidCallback? onEdit;
  final VoidCallback? onDelete;

  static const double _avatarSize = 46;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final accent = AppColors.accentOf(context);
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.card(context),
        borderRadius: BorderRadius.circular(18),
        border: Border.fromBorderSide(AppGlass.hairline(context)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 只留身份：平台头像 + 全名 + 「已导入」徽标。baseUrl、来源、备注
          // 这些说明文字从卡片里撤掉，把空间让给下面一行操作。
          Row(
            children: [
              _avatar(context),
              const SizedBox(width: 11),
              Expanded(
                child: Row(
                  children: [
                    Flexible(
                      child: Text(
                        api.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 16.5,
                          fontWeight: FontWeight.w600,
                          letterSpacing: -0.2,
                          height: 1.2,
                          color: AppColors.onScaffold(context),
                        ),
                      ),
                    ),
                    if (imported != null) ...[
                      const SizedBox(width: 8),
                      _ImportedBadge(label: s.platformApiImported),
                    ],
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 13),
          // 五个操作等分一整条：更新 / 换 API / 导出 / 编辑 / 删除。
          // 不可用的操作保留槽位（置灰），版式不会因为少一个按钮而跳动。
          Container(
            height: 54,
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: AppColors.fill(context),
              borderRadius: BorderRadius.circular(14),
              border: Border.fromBorderSide(AppGlass.hairline(context)),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _SummaryAction(
                  icon: CupertinoIcons.arrow_down_circle,
                  label: s.update,
                  color: accent,
                  busy: updating,
                  onPressed: onUpdate,
                ),
                _actionDivider(context),
                _SummaryAction(
                  icon: CupertinoIcons.arrow_right_arrow_left,
                  label: s.platformApiReplace,
                  onPressed: onReplace,
                ),
                _actionDivider(context),
                _SummaryAction(
                  icon: CupertinoIcons.arrow_up_doc,
                  label: s.export,
                  onPressed: onExport,
                ),
                _actionDivider(context),
                _SummaryAction(
                  icon: CupertinoIcons.pencil,
                  label: s.edit,
                  onPressed: onEdit,
                ),
                _actionDivider(context),
                _SummaryAction(
                  icon: CupertinoIcons.trash,
                  label: s.delete,
                  color: AppColors.error,
                  onPressed: onDelete,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _avatar(BuildContext context) {
    final radius = BorderRadius.circular(13);
    if (api.iconUrl.isNotEmpty) {
      return PlatformIcon(
        url: api.iconUrl,
        size: _avatarSize,
        borderRadius: radius,
      );
    }
    final brand = platformBrandColor(context, api.platformId);
    return Container(
      width: _avatarSize,
      height: _avatarSize,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        borderRadius: radius,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [brand, brand.withValues(alpha: 0.55)],
        ),
      ),
      child: Text(
        _initial,
        style: const TextStyle(
          fontSize: 16,
          fontWeight: FontWeight.w800,
          letterSpacing: -0.4,
          color: CupertinoColors.white,
        ),
      ),
    );
  }

  String get _initial {
    final short = api.shortName.trim();
    if (short.isNotEmpty) {
      return short.substring(0, 1);
    }
    final name = api.name.trim();
    return name.isEmpty ? '?' : name.substring(0, 1);
  }

  Widget _actionDivider(BuildContext context) {
    return Container(
      width: 1,
      margin: const EdgeInsets.symmetric(vertical: 13),
      color: AppColors.hairline(context),
    );
  }
}

/// 平台卡里的一个操作格：图标在上、短标签在下，五个格子等宽。
class _SummaryAction extends StatelessWidget {
  const _SummaryAction({
    required this.icon,
    required this.label,
    required this.onPressed,
    this.color,
    this.busy = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final Color? color;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    final tint = enabled
        ? color ?? AppColors.secondaryText(context)
        : AppColors.mutedText(context).withValues(alpha: 0.55);
    return Expanded(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: enabled ? onPressed : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 9),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              SizedBox(
                width: 17,
                height: 17,
                child: busy
                    ? CupertinoActivityIndicator(radius: 8, color: tint)
                    : KoyzeIcon(icon, size: 17, color: tint),
              ),
              const SizedBox(height: 4),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 10.5,
                  height: 1.1,
                  fontWeight: FontWeight.w600,
                  letterSpacing: -0.1,
                  color: tint,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ImportedBadge extends StatelessWidget {
  const _ImportedBadge({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    final accent = AppColors.accentOf(context);
    return Container(
      height: 20,
      padding: const EdgeInsets.symmetric(horizontal: 7),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: accent.withValues(alpha: 0.15)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 4,
            height: 4,
            decoration: BoxDecoration(color: accent, shape: BoxShape.circle),
          ),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w700,
              color: accent,
            ),
          ),
        ],
      ),
    );
  }
}

class _ImportOption extends StatelessWidget {
  const _ImportOption({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: AppColors.card(context),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              KoyzeIcon(icon, size: 20, color: AppColors.accentOf(context)),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w500,
                        color: AppColors.onScaffold(context),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: AppColors.mutedText(context),
                      ),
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
}

class _ApiCallCard extends StatelessWidget {
  const _ApiCallCard({
    super.key,
    required this.api,
    required this.call,
    required this.expanded,
    required this.onToggle,
    required this.onCopy,
  });

  final PlatformApi api;
  final PlatformApiCall call;
  final bool expanded;
  final VoidCallback onToggle;
  final VoidCallback onCopy;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: AppColors.card(context),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: AppColors.cardBorder(context).withValues(alpha: 0.75),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: onToggle,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(13, 12, 10, 12),
              child: Row(
                children: [
                  _MethodBadge(method: call.method),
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
                          call.id,
                          style: TextStyle(
                            fontSize: 11,
                            fontFamily: 'monospace',
                            color: AppColors.mutedText(context),
                          ),
                        ),
                      ],
                    ),
                  ),
                  KoyzeIcon(
                    expanded
                        ? CupertinoIcons.chevron_up
                        : CupertinoIcons.chevron_down,
                    size: 20,
                    color: AppColors.mutedText(context),
                  ),
                ],
              ),
            ),
          ),
          AnimatedSize(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: expanded
                ? _CallDetails(api: api, call: call, onCopy: onCopy)
                : const SizedBox(width: double.infinity),
          ),
        ],
      ),
    );
  }
}

class _MethodBadge extends StatelessWidget {
  const _MethodBadge({required this.method});

  final PlatformApiMethod method;

  @override
  Widget build(BuildContext context) {
    final post = method == PlatformApiMethod.post;
    // 浅色底上用压深的一档：系统绿/橙直接铺在浅底上做小字，对比度不够。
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

class _CallDetails extends StatelessWidget {
  const _CallDetails({
    required this.api,
    required this.call,
    required this.onCopy,
  });

  final PlatformApi api;
  final PlatformApiCall call;
  final VoidCallback onCopy;

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final example = _exampleOf(api, call);
    final headers = {...api.defaultHeaders, ...call.headers};
    final response = call.response;
    return Padding(
      padding: const EdgeInsets.fromLTRB(13, 0, 13, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CupertinoDivider(
            height: 1,
            color: AppColors.cardBorder(context).withValues(alpha: 0.5),
          ),
          if (call.description.isNotEmpty) ...[
            const SizedBox(height: 11),
            Text(
              call.description,
              style: TextStyle(
                fontSize: 12.5,
                height: 1.45,
                color: AppColors.secondaryText(context),
              ),
            ),
          ],
          const SizedBox(height: 11),
          _CodeBox(text: call.url),
          if (call.chainLength > 1) ...[
            const SizedBox(height: 8),
            _LabelValue(
              label: '后续步骤',
              value: _chainSummary(call),
              monospace: true,
            ),
          ],
          if (call.sign != null) ...[
            const SizedBox(height: 8),
            _LabelValue(
              label: '签名',
              value:
                  '${call.sign!.algorithm.apiName} → '
                  '${call.sign!.target.name}.${call.sign!.field}',
              monospace: true,
            ),
          ],
          if (call.textDecode != PlatformApiTextDecode.none) ...[
            const SizedBox(height: 8),
            _LabelValue(
              label: '文本解码',
              value: call.textDecode.name,
              monospace: true,
            ),
          ],
          if (call.extract.isNotEmpty) ...[
            const SizedBox(height: 8),
            _LabelValue(
              label: '上游取值',
              value: call.extract.entries
                  .map((entry) => '${entry.key} = ${entry.value}')
                  .join('，'),
              monospace: true,
            ),
          ],
          if (example != null) ...[
            const SizedBox(height: 8),
            _LabelValue(
              label: s.platformApiSample,
              value: example.uri.toString(),
              monospace: true,
            ),
          ],
          const SizedBox(height: 13),
          _SectionTitle(s.platformApiParams),
          if (call.query.isEmpty)
            _MutedLine(s.platformApiNoParams)
          else
            _KeyValueTable(entries: call.query),
          if (call.body.isNotEmpty) ...[
            const SizedBox(height: 13),
            _SectionTitle(
              '${s.platformApiEncoding} · ${_encodingLabel(call.bodyEncoding)}',
            ),
            _CodeBox(
              text: const JsonEncoder.withIndent('  ').convert(call.body),
            ),
          ],
          const SizedBox(height: 13),
          _SectionTitle(s.platformApiHeaders),
          _KeyValueTable(entries: headers),
          if (response != null) ...[
            const SizedBox(height: 13),
            _SectionTitle(s.platformApiResponse),
            if (response.listPath.isNotEmpty)
              _LabelValue(
                label: s.platformApiListPath,
                value: response.listPath,
                monospace: true,
              ),
            if (response.fields.isNotEmpty)
              _KeyValueTable(entries: response.fields),
            if (response.durationUnit == 'milliseconds')
              const _MutedLine('duration unit: milliseconds'),
            for (final note in response.notes) _BulletLine(note),
          ],
          if (call.notes.isNotEmpty) ...[
            const SizedBox(height: 13),
            _SectionTitle(s.platformApiNotes),
            for (final note in call.notes) _BulletLine(note),
          ],
          const SizedBox(height: 13),
          Row(
            children: [
              Text(
                s.platformApiTimeout(call.timeoutSeconds),
                style: TextStyle(
                  fontSize: 11.5,
                  color: AppColors.mutedText(context),
                ),
              ),
              const Spacer(),
              CupertinoButton(
                onPressed: onCopy,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                minimumSize: const Size(0, 30),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    KoyzeIcon(
                      CupertinoIcons.doc_on_doc,
                      size: 15,
                      color: AppColors.accentOf(context),
                    ),
                    const SizedBox(width: 5),
                    Text(
                      s.platformApiCopyCall,
                      style: TextStyle(
                        fontSize: 12.5,
                        color: AppColors.accentOf(context),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  static String _encodingLabel(PlatformApiBodyEncoding encoding) {
    return switch (encoding) {
      PlatformApiBodyEncoding.none => 'query',
      PlatformApiBodyEncoding.form => 'x-www-form-urlencoded',
      PlatformApiBodyEncoding.json => 'JSON',
    };
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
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

class _CodeBox extends StatelessWidget {
  const _CodeBox({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
      decoration: BoxDecoration(
        color: AppColors.fill(context),
        borderRadius: BorderRadius.circular(9),
      ),
      child: Text(
        text,
        style: TextStyle(
          fontSize: 11.5,
          height: 1.45,
          fontFamily: 'monospace',
          color: AppColors.secondaryText(context),
        ),
      ),
    );
  }
}

class _LabelValue extends StatelessWidget {
  const _LabelValue({
    required this.label,
    required this.value,
    this.monospace = false,
  });

  final String label;
  final String value;
  final bool monospace;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 86,
            child: Text(
              label,
              style: TextStyle(
                fontSize: 11.5,
                color: AppColors.mutedText(context),
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: TextStyle(
                fontSize: 11.5,
                height: 1.4,
                fontFamily: monospace ? 'monospace' : null,
                color: AppColors.secondaryText(context),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _KeyValueTable extends StatelessWidget {
  const _KeyValueTable({required this.entries});

  final Map<Object?, Object?> entries;

  @override
  Widget build(BuildContext context) {
    if (entries.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final entry in entries.entries)
          Padding(
            padding: const EdgeInsets.only(bottom: 3),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 118,
                  child: Text(
                    '${entry.key}',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontFamily: 'monospace',
                      color: AppColors.mutedText(context),
                    ),
                  ),
                ),
                Expanded(
                  child: Text(
                    _displayValue(entry.value),
                    style: TextStyle(
                      fontSize: 11.5,
                      height: 1.4,
                      fontFamily: 'monospace',
                      color: AppColors.secondaryText(context),
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  static String _displayValue(Object? value) {
    if (value == null) return '—';
    if (value is String) return value.isEmpty ? '""' : value;
    if (value is Map || value is List) {
      try {
        return jsonEncode(value);
      } catch (_) {
        return '$value';
      }
    }
    return '$value';
  }
}

class _MutedLine extends StatelessWidget {
  const _MutedLine(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: TextStyle(fontSize: 11.5, color: AppColors.mutedText(context)),
    );
  }
}

class _BulletLine extends StatelessWidget {
  const _BulletLine(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 5, right: 6),
            child: Container(
              width: 3,
              height: 3,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: AppColors.mutedText(context),
              ),
            ),
          ),
          Expanded(
            child: Text(
              text,
              style: TextStyle(
                fontSize: 11.5,
                height: 1.45,
                color: AppColors.mutedText(context),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
