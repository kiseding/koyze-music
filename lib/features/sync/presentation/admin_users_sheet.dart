import 'package:flutter/cupertino.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/fx_icon_button.dart';
import '../../../core/widgets/koyze_modal.dart';
import '../../../core/widgets/koyze_sheet.dart';
import '../../../core/widgets/loading_widget.dart';
import '../../../l10n/app_strings.dart';

import 'package:koyze/core/widgets/koyze_icon.dart';
class AdminUsersSheet extends StatefulWidget {
  const AdminUsersSheet({
    super.key,
    required this.users,
    required this.onCreate,
    required this.onDelete,
  });

  final List<Map<String, dynamic>> users;
  final Future<void> Function(String username, String password) onCreate;
  final Future<void> Function(int id) onDelete;

  @override
  State<AdminUsersSheet> createState() => _AdminUsersSheetState();
}

class _AdminUsersSheetState extends State<AdminUsersSheet> {
  bool _busy = false;
  String? _error;

  Future<void> _run(
    Future<void> Function() action, {
    required String success,
    required String failure,
  }) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
      if (mounted && ModalRoute.isCurrentOf(context) == true) {
        Navigator.pop(context, success);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = '$failure: $e';
      });
    }
  }

  Future<void> _create() async {
    final s = S.of(context);
    var username = '';
    var password = '';
    final confirmed = await showKoyzeDialog<bool>(
      context: context,
      builder: (dialog) => KoyzeDialog(
        title: Text(s.newUser),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CupertinoTextField(
              textInputAction: TextInputAction.next,
              placeholder: s.username,
              placeholderStyle: TextStyle(
                color: AppColors.mutedText(dialog),
                fontSize: 14,
              ),
              style: TextStyle(
                color: AppColors.onScaffold(dialog),
                fontSize: 14,
              ),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: AppColors.fill2(dialog),
                borderRadius: BorderRadius.circular(8),
              ),
              onChanged: (value) => username = value.trim(),
            ),
            const SizedBox(height: 12),
            CupertinoTextField(
              textInputAction: TextInputAction.done,
              obscureText: true,
              placeholder: s.password,
              placeholderStyle: TextStyle(
                color: AppColors.mutedText(dialog),
                fontSize: 14,
              ),
              style: TextStyle(
                color: AppColors.onScaffold(dialog),
                fontSize: 14,
              ),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: AppColors.fill2(dialog),
                borderRadius: BorderRadius.circular(8),
              ),
              onChanged: (value) => password = value,
              onSubmitted: (_) => Navigator.pop(dialog, true),
            ),
          ],
        ),
        actions: [
          CupertinoButton(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            onPressed: () => Navigator.pop(dialog),
            child: Text(s.cancel),
          ),
          CupertinoButton.filled(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            onPressed: () => Navigator.pop(dialog, true),
            child: Text(s.create),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    await _run(
      () => widget.onCreate(username, password),
      success: s.userCreated,
      failure: s.createFailed,
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    final accent = AppColors.accentOf(context);
    return SafeArea(
      top: false,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          KoyzeSheetTitle(
            title: s.userList,
            closeTooltip: s.close,
            onClose: () => Navigator.pop(context),
            action: _busy
                ? const SizedBox.square(
                    dimension: 20,
                    child: AppLoadingIndicator(strokeWidth: 2),
                  )
                : DecoratedBox(
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: accent.withValues(alpha: 0.12),
                    ),
                    child: FxIconButton(
                      constraints: const BoxConstraints.tightFor(
                        width: 36,
                        height: 36,
                      ),
                      tooltip: s.newUser,
                      icon: KoyzeIcon(CupertinoIcons.add, color: accent, size: 20),
                      onPressed: _create,
                    ),
                  ),
            subtitleWidget: _error == null
                ? null
                : Text(
                    _error!,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: AppColors.error,
                      fontSize: 12,
                    ),
                  ),
          ),
          if (widget.users.isEmpty)
            Padding(
              padding: const EdgeInsets.all(20),
              child: Text(s.noData, textAlign: TextAlign.center),
            )
          else
            Flexible(
              child: ListView.builder(
                shrinkWrap: true,
                padding: const EdgeInsets.only(bottom: 8),
                itemCount: widget.users.length,
                itemBuilder: (context, index) {
                  final user = widget.users[index];
                  final admin = user['role'] == 'admin';
                  final name = '${user['username']}';
                  final id = '${user['id']}';
                  return KoyzeSheetAction(
                    icon: admin
                        ? CupertinoIcons.shield_lefthalf_fill
                        : CupertinoIcons.person_fill,
                    tone: admin ? accent : AppColors.mutedText(context),
                    label: name,
                    subtitle: admin ? s.adminUser(id) : s.normalUser(id),
                    onTap: null,
                    trailing: admin
                        ? null
                        : FxIconButton(
                            tooltip: s.deleteUser(name),
                            icon: const KoyzeIcon(
                              CupertinoIcons.trash,
                              size: 20,
                            ),
                            color: AppColors.error,
                            onPressed: _busy
                                ? null
                                : () => _run(
                                    () => widget.onDelete(int.parse(id)),
                                    success: s.deletedUser(name),
                                    failure: s.deleteFailed,
                                  ),
                          ),
                  );
                },
              ),
            ),
        ],
      ),
    );
  }
}
