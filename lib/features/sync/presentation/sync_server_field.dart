import 'package:flutter/cupertino.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/auto_text_input.dart';
import '../../../core/widgets/koyze_menu.dart';
import '../../../l10n/app_strings.dart';

import 'package:koyze/core/widgets/koyze_icon.dart';
/// The parent always receives the complete address, including any manual scheme.
class SyncServerField extends StatefulWidget {
  const SyncServerField({
    super.key,
    required this.initialAddress,
    required this.onChanged,
    required this.onSubmitted,
    this.textInputAction = TextInputAction.done,
    this.label,
  });

  final String initialAddress;
  final ValueChanged<String> onChanged;
  final VoidCallback onSubmitted;
  final TextInputAction textInputAction;
  final String? label;

  @override
  State<SyncServerField> createState() => _SyncServerFieldState();
}

class _SyncServerFieldState extends State<SyncServerField> {
  static final _prefix = RegExp(
    r'^([a-z][a-z0-9+.-]*)://',
    caseSensitive: false,
  );
  static const _schemes = ['https', 'http', ''];
  final _controller = TextEditingController();
  String _scheme = 'https';

  @override
  void initState() {
    super.initState();
    _controller.text = widget.initialAddress.trim();
    _splitPrefix();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _splitPrefix() {
    final text = _controller.text.trim();
    final match = _prefix.firstMatch(text);
    if (match == null) return;
    final scheme = match[1]!.toLowerCase();
    _scheme = _schemes.contains(scheme) ? scheme : '';
    if (_scheme.isNotEmpty) {
      final address = text.substring(match.end);
      _controller.value = TextEditingValue(
        text: address,
        selection: TextSelection.collapsed(offset: address.length),
      );
    }
  }

  String get _address {
    final text = _controller.text.trim();
    if (text.isEmpty || _scheme.isEmpty) return text;
    return '$_scheme://$text';
  }

  void _changed(String? selection) {
    setState(() {
      if (selection == null) {
        if (_scheme.isNotEmpty) _splitPrefix();
      } else {
        if (selection.isNotEmpty && _scheme.isEmpty) _splitPrefix();
        _scheme = selection;
      }
    });
    widget.onChanged(_address);
  }

  @override
  Widget build(BuildContext context) {
    final copy = S.of(context);
    final http =
        _scheme == 'http' ||
        (_scheme.isEmpty &&
            _prefix.firstMatch(_address)?[1]?.toLowerCase() == 'http');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.label != null && widget.label!.isNotEmpty) ...[
          Text(
            widget.label!,
            style: TextStyle(
              color: AppColors.mutedText(context),
              fontSize: 12,
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(height: 6),
        ],
        DecoratedBox(
          decoration: BoxDecoration(
            color: AppColors.fill(context),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AppColors.cardBorder(context)),
          ),
          child: Row(
            children: [
              // Keep the protocol menu outside CupertinoTextField's internal
              // TextSelectionGestureDetector so taps never fight field focus.
              KoyzePopupMenuButton<String>(
                initialValue: _scheme,
                onSelected: _changed,
                anchorRadius: 10,
                itemBuilder: (_) => [
                  for (final scheme in _schemes)
                    PopupMenuItem(
                      value: scheme,
                      child: Text(
                        scheme.isEmpty ? copy.syncManualScheme : '$scheme://',
                      ),
                    ),
                ],
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        _scheme.isEmpty ? copy.syncManualScheme : '$_scheme://',
                        style: TextStyle(
                          fontSize: 14,
                          color: AppColors.onScaffold(context),
                        ),
                      ),
                      const SizedBox(width: 2),
                      KoyzeIcon(
                        CupertinoIcons.chevron_down,
                        size: 13,
                        color: AppColors.mutedText(context),
                      ),
                    ],
                  ),
                ),
              ),
              Container(
                width: 0.7,
                height: 20,
                color: AppColors.cardBorder(context),
              ),
              Expanded(
                child: CupertinoTextField(
                  controller: _controller,
                  keyboardType: desktopSafeKeyboardType(TextInputType.url),
                  textInputAction: widget.textInputAction,
                  autocorrect: false,
                  onChanged: (_) => _changed(null),
                  onSubmitted: (_) => widget.onSubmitted(),
                  style: TextStyle(
                    color: AppColors.onScaffold(context),
                    fontSize: 14,
                  ),
                  placeholder: _scheme.isEmpty
                      ? 'https://sync.example.com'
                      : http
                      ? '192.168.1.10:8787'
                      : 'sync.example.com',
                  placeholderStyle: TextStyle(
                    color: AppColors.mutedText(context),
                    fontSize: 13,
                  ),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 12,
                  ),
                  decoration: null,
                ),
              ),
            ],
          ),
        ),
        if (http) ...[
          const SizedBox(height: 6),
          Text(
            copy.syncHttpHint,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: AppColors.mutedText(context),
              fontSize: 11.5,
              height: 1.35,
            ),
          ),
        ],
      ],
    );
  }
}
