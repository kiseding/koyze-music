import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/auto_text_input.dart';
import '../../../l10n/app_strings.dart';

/// The parent always receives the complete address, including any manual scheme.
class SyncServerField extends StatefulWidget {
  const SyncServerField({
    super.key,
    required this.initialAddress,
    required this.onChanged,
    required this.onSubmitted,
    this.textInputAction = TextInputAction.done,
    this.decoration = const InputDecoration(),
  });

  final String initialAddress;
  final ValueChanged<String> onChanged;
  final VoidCallback onSubmitted;
  final TextInputAction textInputAction;
  final InputDecoration decoration;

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
    return TextField(
      controller: _controller,
      keyboardType: desktopSafeKeyboardType(TextInputType.url),
      textInputAction: widget.textInputAction,
      autocorrect: false,
      onChanged: (_) => _changed(null),
      onSubmitted: (_) => widget.onSubmitted(),
      style: TextStyle(color: AppColors.onScaffold(context)),
      decoration: widget.decoration.copyWith(
        floatingLabelBehavior: FloatingLabelBehavior.always,
        hintText: _scheme.isEmpty
            ? 'https://sync.example.com'
            : http
            ? '192.168.1.10:8787'
            : 'sync.example.com',
        helperText: http ? copy.syncHttpHint : null,
        helperMaxLines: 3,
        prefixIcon: Padding(
          padding: const EdgeInsets.only(left: 12, right: 6),
          child: DropdownButtonHideUnderline(
            child: DropdownButton<String>(
              value: _scheme,
              isDense: true,
              borderRadius: BorderRadius.circular(12),
              style: TextStyle(
                fontSize: 14,
                color: AppColors.onScaffold(context),
              ),
              items: [
                for (final scheme in _schemes)
                  DropdownMenuItem(
                    value: scheme,
                    child: Text(
                      scheme.isEmpty ? copy.syncManualScheme : '$scheme://',
                    ),
                  ),
              ],
              onChanged: _changed,
            ),
          ),
        ),
      ),
    );
  }
}
