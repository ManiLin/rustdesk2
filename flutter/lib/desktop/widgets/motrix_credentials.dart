import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_hbb/common.dart';
import 'package:flutter_hbb/common/motrix_activity.dart';
import 'package:flutter_hbb/models/platform_model.dart';
import 'package:flutter_hbb/models/server_model.dart';
import 'package:window_manager/window_manager.dart';

/// The same ID and temporary password controls in the overview and status bar.
class MotrixCredentials extends StatefulWidget {
  final String id;
  final String? password;
  final bool compact;
  final VoidCallback? onEdit;

  MotrixCredentials({
    super.key,
    required ServerModel model,
    this.compact = false,
    this.onEdit,
  })  : id = model.serverId.text,
        password = _temporaryPassword(model);

  static String? _temporaryPassword(ServerModel model) {
    final value = model.serverPasswd.text;
    if (model.approveMode == 'click' ||
        model.verificationMethod == kUsePermanentPassword ||
        value.isEmpty ||
        value == '-' ||
        value == translate('Generating ...')) {
      return null;
    }
    return value;
  }

  @override
  State<MotrixCredentials> createState() => _MotrixCredentialsState();
}

class _MotrixCredentialsState extends State<MotrixCredentials>
    with WindowListener {
  bool _revealed = false;

  @override
  void initState() {
    super.initState();
    windowManager.addListener(this);
  }

  @override
  void dispose() {
    windowManager.removeListener(this);
    super.dispose();
  }

  @override
  void didUpdateWidget(MotrixCredentials oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.password != widget.password || oldWidget.id != widget.id) {
      _revealed = false;
    }
  }

  void _hide() {
    if (_revealed && mounted) setState(() => _revealed = false);
  }

  @override
  void onWindowBlur() => _hide();

  @override
  void onWindowMinimize() => _hide();

  @override
  void onWindowClose() => _hide();

  Future<void> _copy(String value, String confirmation) async {
    try {
      await Clipboard.setData(ClipboardData(text: value));
      showToast(confirmation);
    } on PlatformException {
      showToast(motrixText('Copy failed', 'Не удалось скопировать'));
    }
  }

  Widget _action(IconData icon, String tooltip, VoidCallback onTap) {
    final size = widget.compact ? 24.0 : 30.0;
    return IconButton(
      tooltip: tooltip,
      icon: Icon(icon),
      iconSize: widget.compact ? 15 : 18,
      constraints: BoxConstraints.tightFor(width: size, height: size),
      padding: EdgeInsets.zero,
      onPressed: onTap,
    );
  }

  Widget _field(String label, String value, List<Widget> actions,
      {bool isId = false}) {
    final compact = widget.compact;
    final row = Row(mainAxisSize: MainAxisSize.min, children: [
      Text(label,
          style: TextStyle(
              fontSize: compact ? 12 : 13,
              color: Theme.of(context)
                  .textTheme
                  .titleLarge
                  ?.color
                  ?.withOpacity(0.75))),
      const SizedBox(width: 8),
      Text(value,
          style: TextStyle(
              fontSize: compact ? 12 : (isId ? 26 : 17),
              fontWeight: FontWeight.w600,
              letterSpacing: 0.4)),
      const SizedBox(width: 4),
      ...actions,
    ]);
    final field = FittedBox(
        fit: BoxFit.scaleDown, alignment: Alignment.centerLeft, child: row);
    if (!compact) return field;
    return Container(
      constraints: const BoxConstraints(minHeight: 30),
      padding: const EdgeInsets.only(left: 12, right: 4),
      decoration: BoxDecoration(
        color: homeFillColor(context),
        borderRadius: BorderRadius.circular(999),
      ),
      child: field,
    );
  }

  @override
  Widget build(BuildContext context) {
    final password = widget.password;
    final fields = [
      _field(
          translate('ID'),
          widget.id,
          [
            if (widget.id.isNotEmpty &&
                widget.id != translate('Generating ...'))
              _action(
                  Icons.copy_rounded,
                  motrixText('Copy ID', 'Копировать ID'),
                  () => _copy(
                      widget.id, motrixText('ID copied', 'ID скопирован'))),
          ],
          isId: true),
      if (password != null || widget.compact)
        _field(
          translate('Password'),
          password == null ? '—' : (_revealed ? password : '••••••'),
          [
            if (password != null) ...[
              _action(
                _revealed
                    ? Icons.visibility_off_outlined
                    : Icons.visibility_outlined,
                _revealed
                    ? motrixText('Hide password', 'Скрыть пароль')
                    : motrixText('Show password', 'Показать пароль'),
                () => setState(() => _revealed = !_revealed),
              ),
              _action(
                  Icons.copy_rounded,
                  motrixText('Copy password', 'Копировать пароль'),
                  () => _copy(password,
                      motrixText('Password copied', 'Пароль скопирован'))),
              if (widget.compact)
                _action(Icons.refresh_rounded, translate('Refresh Password'),
                    () {
                  _hide();
                  bind.mainUpdateTemporaryPassword();
                }),
            ],
            if (widget.onEdit != null)
              _action(Icons.edit_outlined, translate('Change Password'),
                  widget.onEdit!),
          ],
        ),
    ];
    return widget.compact
        ? Wrap(spacing: 8, runSpacing: 6, children: fields)
        : Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: fields);
  }
}
