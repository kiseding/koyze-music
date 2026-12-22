import 'dart:convert';

import 'package:flutter/cupertino.dart';

import '../../../core/theme/app_colors.dart';

/// 展示发布页和 CHANGELOG 共同使用的小标题、列表与行内标记。
class ReleaseNotes extends StatelessWidget {
  const ReleaseNotes(this.notes, {super.key});

  final String notes;

  static final _heading = RegExp(r'^#{1,6}\s+');
  static final _bullet = RegExp(r'^[-*+•]\s+');
  static final _inline = RegExp(r'`([^`]+)`|\*\*(.+?)\*\*');

  @override
  Widget build(BuildContext context) {
    final children = <Widget>[];
    final headingStyle = TextStyle(
      fontWeight: FontWeight.w700,
      fontSize: 15,
      color: AppColors.onScaffold(context),
    );
    final bodyStyle = TextStyle(color: AppColors.secondaryText(context));
    for (final line in const LineSplitter().convert(notes)) {
      final text = line.trim();
      if (text.isEmpty) continue;
      final heading = _heading.hasMatch(text);
      final bullet = _bullet.hasMatch(text);
      final content = text.replaceFirst(heading ? _heading : _bullet, '');
      final label = Text.rich(
        _inlineText(content, context),
        style: heading ? headingStyle : bodyStyle,
      );
      if (children.isNotEmpty) children.add(SizedBox(height: heading ? 14 : 6));
      children.add(
        bullet
            ? Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('•  ', style: bodyStyle),
                  Expanded(child: label),
                ],
              )
            : Semantics(header: heading, child: label),
      );
    }
    final body = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: children,
    );
    // 竖屏只滚动长说明，保留底部操作；横屏沿用对话框整体滚动。
    final height = MediaQuery.sizeOf(context).height;
    if (height < 600) return body;
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: (height - 390).clamp(180, 460)),
      child: SingleChildScrollView(primary: false, child: body),
    );
  }

  static TextSpan _inlineText(String text, BuildContext context) {
    final spans = <TextSpan>[];
    var start = 0;
    for (final match in _inline.allMatches(text)) {
      if (match.start > start) {
        spans.add(TextSpan(text: text.substring(start, match.start)));
      }
      spans.add(
        TextSpan(
          text: match[1] ?? match[2],
          style: match[1] != null
              ? TextStyle(
                  fontFamily: 'monospace',
                  backgroundColor: AppColors.fill(context),
                )
              : const TextStyle(fontWeight: FontWeight.w700),
        ),
      );
      start = match.end;
    }
    if (start == 0) return TextSpan(text: text);
    if (start < text.length) spans.add(TextSpan(text: text.substring(start)));
    return TextSpan(children: spans);
  }
}
