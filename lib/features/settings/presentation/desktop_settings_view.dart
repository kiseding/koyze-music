import 'package:flutter/cupertino.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/theme/desktop_type.dart';
import '../../../core/widgets/fx_switch.dart';
import '../../../core/widgets/koyze_icon.dart';
import '../../../core/widgets/tv_focusable.dart';
import '../../../core/widgets/root_shell_layout.dart';
import '../domain/settings_search.dart';
import 'settings_entry.dart';

/// 桌面端精致多栏设置页（无二级侧栏，避免与左侧主导航双栏套娃）。
///
/// 100% 复用 [SettingsSectionSpec] / [SettingsEntry] 数据与 [searchSettings]，
/// 按桌面鼠标精度收紧行高、图标、字体与开关比例，在宽画布下以 2–3 列舒展铺开。
class DesktopSettingsView extends StatefulWidget {
  const DesktopSettingsView({
    super.key,
    required this.sections,
    this.bottomPadding = 116,
  });

  final List<SettingsSectionSpec> sections;
  final double bottomPadding;

  @override
  State<DesktopSettingsView> createState() => _DesktopSettingsViewState();
}

class _DesktopSettingsViewState extends State<DesktopSettingsView> {
  final TextEditingController _searchController = TextEditingController();
  String _query = '';

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tv = DesktopShellScope.isTvOf(context);
    final sections = widget.sections;
    if (sections.isEmpty) return const SizedBox.shrink();
    final isSearching = _query.trim().isNotEmpty;
    final matches = isSearching
        ? searchSettings(buildSettingsIndex(sections), _query)
        : const <SettingsSearchItem>[];

    return LayoutBuilder(
      builder: (context, constraints) {
        final horizontalPad = constraints.maxWidth >= 980 ? 28.0 : 20.0;
        final columnCount = constraints.maxWidth >= (tv ? 1280 : 1140)
            ? 3
            : (constraints.maxWidth >= (tv ? 640 : 600) ? 2 : 1);

        return Align(
          alignment: Alignment.topCenter,
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(
              horizontalPad,
              20,
              horizontalPad,
              widget.bottomPadding,
            ),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 1200),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // 顶部精致页头 + 右侧内联筛选框
                  Row(
                    children: [
                      Text(
                        '设置',
                        style: DesktopType.pageTitle(
                          context,
                          TextStyle(
                            fontSize: tv ? 23 : 20,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.3,
                            color: AppColors.onScaffold(context),
                          ),
                        ),
                      ),
                      const Spacer(),
                      SizedBox(
                        width: 240,
                        height: tv ? 38 : 31,
                        child: TvTextEntry(
                          builder: (field) => CupertinoTextField(
                            focusNode: field,
                            controller: _searchController,
                            placeholder: '筛选设置项…',
                            placeholderStyle: TextStyle(
                              fontSize: 12.5,
                              color: AppColors.mutedText(context),
                            ),
                            style: TextStyle(
                              fontSize: 12.5,
                              color: AppColors.onScaffold(context),
                            ),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 4,
                            ),
                            prefix: Padding(
                              padding: const EdgeInsets.only(left: 9),
                              child: KoyzeIcon(
                                CupertinoIcons.search,
                                size: 13.5,
                                color: AppColors.mutedText(context),
                              ),
                            ),
                            suffix: _query.isEmpty
                                ? null
                                : TvFocusable(
                                    semanticLabel: '清空筛选',
                                    onTap: () {
                                      _searchController.clear();
                                      setState(() => _query = '');
                                    },
                                    child: Padding(
                                      padding: const EdgeInsets.only(right: 7),
                                      child: KoyzeIcon(
                                        CupertinoIcons.clear_circled_solid,
                                        size: 13.5,
                                        color: AppColors.mutedText(context),
                                      ),
                                    ),
                                  ),
                            decoration: BoxDecoration(
                              color: AppColors.card(context),
                              borderRadius: BorderRadius.circular(9),
                              border: Border.all(
                                color: AppColors.hairline(context),
                                width: 0.6,
                              ),
                            ),
                            onChanged: (value) =>
                                setState(() => _query = value),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  if (isSearching)
                    _buildSearchResults(context, matches)
                  else
                    _buildBalancedColumns(context, sections, columnCount),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildBalancedColumns(
    BuildContext context,
    List<SettingsSectionSpec> sections,
    int columnCount,
  ) {
    final columns = List.generate(columnCount, (_) => <Widget>[]);
    final weights = List.filled(columnCount, 0);

    for (final section in sections) {
      final weight = section.entries.length + 2;
      final card = Padding(
        padding: const EdgeInsets.only(bottom: 18),
        child: _DesktopSectionBlock(section: section),
      );
      var target = 0;
      for (var i = 1; i < columnCount; i++) {
        if (weights[i] < weights[target]) target = i;
      }
      columns[target].add(card);
      weights[target] += weight;
    }

    if (columnCount == 1) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: columns.first,
      );
    }

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (var i = 0; i < columnCount; i++) ...[
          if (i > 0) const SizedBox(width: 16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: columns[i],
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildSearchResults(
    BuildContext context,
    List<SettingsSearchItem> matches,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 4, bottom: 10),
          child: Text(
            '筛选结果（${matches.length}）',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: AppColors.mutedText(context),
            ),
          ),
        ),
        if (matches.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 32),
            child: Text(
              '没有匹配的设置项',
              style: TextStyle(
                fontSize: 13.5,
                color: AppColors.mutedText(context),
              ),
            ),
          )
        else
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 820),
            child: _DesktopSettingsGroupCard(
              children: [
                for (var i = 0; i < matches.length; i++) ...[
                  if (i > 0) _DividerLine(color: AppColors.hairline(context)),
                  _DesktopSettingRow(
                    entry: matches[i].entry,
                    sectionBadge: matches[i].sectionLabel,
                  ),
                ],
              ],
            ),
          ),
      ],
    );
  }
}

class _DesktopSectionBlock extends StatelessWidget {
  const _DesktopSectionBlock({required this.section});

  final SettingsSectionSpec section;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (section.title.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(left: 4, bottom: 7),
            child: Text(
              section.title,
              style: TextStyle(
                fontSize: 12.2,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.15,
                color: AppColors.mutedText(context),
              ),
            ),
          ),
        _DesktopSettingsGroupCard(
          children: [
            for (var i = 0; i < section.entries.length; i++) ...[
              if (i > 0) _DividerLine(color: AppColors.hairline(context)),
              _DesktopSettingRow(entry: section.entries[i]),
            ],
          ],
        ),
      ],
    );
  }
}

class _DesktopSettingsGroupCard extends StatelessWidget {
  const _DesktopSettingsGroupCard({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(13),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: AppColors.card(context),
          borderRadius: BorderRadius.circular(13),
          border: Border.all(
            color: AppColors.hairline(context).withValues(alpha: 0.72),
            width: 0.6,
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children,
        ),
      ),
    );
  }
}

class _DividerLine extends StatelessWidget {
  const _DividerLine({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: 50, right: 12),
      child: SizedBox(height: 0.5, child: ColoredBox(color: color)),
    );
  }
}

class _DesktopSettingRow extends StatefulWidget {
  const _DesktopSettingRow({required this.entry, this.sectionBadge});

  final SettingsEntry entry;
  final String? sectionBadge;

  @override
  State<_DesktopSettingRow> createState() => _DesktopSettingRowState();
}

class _DesktopSettingRowState extends State<_DesktopSettingRow> {
  @override
  Widget build(BuildContext context) {
    final entry = widget.entry;
    final tv = DesktopShellScope.isTvOf(context);
    final clickable = entry.onTap != null || entry.isToggle;
    final accent = AppColors.accentOf(context);
    final iconColor = entry.iconTone ?? accent;

    final Widget? subtitleWidget = entry.subtitleBuilder != null
        ? DefaultTextStyle.merge(
            style: TextStyle(
              fontSize: tv ? 12.5 : 11.5,
              height: 1.3,
              color: AppColors.mutedText(context),
            ),
            child: entry.subtitleBuilder!(context),
          )
        : (entry.subtitle.isNotEmpty
              ? Text(
                  entry.subtitle,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: tv ? 12.5 : 11.5,
                    height: 1.3,
                    color: AppColors.mutedText(context),
                  ),
                )
              : null);

    Widget? trailing;
    if (entry.isToggle) {
      trailing = FxSwitch(
        value: entry.toggleValue ?? false,
        onChanged: entry.onToggle,
      );
    } else if (entry.trailing != null) {
      trailing = entry.trailing;
    } else if (entry.onTap != null) {
      trailing = KoyzeIcon(
        CupertinoIcons.chevron_forward,
        size: 13,
        color: AppColors.mutedText(context),
      );
    }

    final iconBoxSize = tv ? 32.0 : 26.0;
    return TvFocusable(
      semanticLabel: entry.title,
      canRequestFocus: clickable,
      onTap: entry.isToggle
          ? () => entry.onToggle!(!(entry.toggleValue ?? false))
          : entry.onTap,
      borderRadius: BorderRadius.circular(9),
      builder: (context, focused, hovered) {
        return Container(
          constraints: BoxConstraints(minHeight: tv ? 54 : 44),
          color: (focused || hovered) && clickable
              ? AppColors.fill(context).withValues(alpha: 0.5)
              : const Color(0x00000000),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          child: Row(
            children: [
              if (entry.icon != null) ...[
                Container(
                  width: iconBoxSize,
                  height: iconBoxSize,
                  decoration: BoxDecoration(
                    color: iconColor.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(7),
                  ),
                  alignment: Alignment.center,
                  child: KoyzeIcon(
                    entry.icon!,
                    size: tv ? 16 : 14,
                    color: iconColor,
                  ),
                ),
                const SizedBox(width: 10),
              ],
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            entry.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: tv ? 15 : 13.2,
                              fontWeight: FontWeight.w500,
                              height: 1.25,
                              color: AppColors.onScaffold(context),
                            ),
                          ),
                        ),
                        if (widget.sectionBadge != null &&
                            widget.sectionBadge!.isNotEmpty) ...[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 5.5,
                              vertical: 1.5,
                            ),
                            decoration: BoxDecoration(
                              color: AppColors.fill(context),
                              borderRadius: BorderRadius.circular(4.5),
                            ),
                            child: Text(
                              widget.sectionBadge!,
                              style: TextStyle(
                                fontSize: 10.5,
                                color: AppColors.mutedText(context),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                    if (subtitleWidget != null) ...[
                      const SizedBox(height: 2),
                      subtitleWidget,
                    ],
                  ],
                ),
              ),
              if (trailing != null) ...[
                const SizedBox(width: 10),
                ExcludeFocus(excluding: tv && entry.isToggle, child: trailing),
              ],
            ],
          ),
        );
      },
    );
  }
}
