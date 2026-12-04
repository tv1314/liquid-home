import 'package:material_ui/material_ui.dart';

import '../../core/glass.dart';
import '../../data/api.dart';

/// 登录弹窗：输入账号密码，成功后调用方负责刷新设置与桌面。
Future<void> showLoginDialog(BuildContext context, ApiClient api) {
  return showGlassDialog<void>(
    context: context,
    maxWidth: 380,
    builder: (BuildContext context) => _LoginDialog(api: api),
  );
}

class _LoginDialog extends StatefulWidget {
  const _LoginDialog({required this.api});

  final ApiClient api;

  @override
  State<_LoginDialog> createState() => _LoginDialogState();
}

class _LoginDialogState extends State<_LoginDialog> {
  final TextEditingController _username = TextEditingController();
  final TextEditingController _password = TextEditingController();
  final FocusNode _passwordFocus = FocusNode();

  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _username.dispose();
    _password.dispose();
    _passwordFocus.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    final String username = _username.text.trim();
    final String password = _password.text;
    if (username.isEmpty || password.isEmpty) {
      setState(() => _error = '请输入账号和密码');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.api.login(username, password);
      if (mounted) Navigator.of(context).pop();
    } on ApiException catch (error) {
      if (!mounted) return;
      setState(() {
        _error = error.message;
        _busy = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _error = '无法连接后端服务';
        _busy = false;
      });
    }
  }

  InputDecoration _decoration(String hint) {
    return InputDecoration(
      isDense: true,
      filled: true,
      fillColor: AppColors.glassStrong,
      hintText: hint,
      hintStyle: TextStyle(color: AppColors.inkFaint, fontSize: 12.5),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: AppColors.stroke),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: AppColors.stroke),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: AppColors.accent),
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
    );
  }

  @override
  Widget build(BuildContext context) {
    return GlassPanel(
      radius: 28,
      padding: const EdgeInsets.fromLTRB(22, 18, 22, 18),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          GlassDialogHeader(
            title: '登录',
            subtitle: '登录后可编辑自己的桌面',
            trailing: GlassIconButton(
              icon: Icons.close_rounded,
              size: 30,
              iconSize: 15,
              onTap: () => Navigator.of(context).pop(),
            ),
          ),
          const SizedBox(height: 18),
          TextField(
            controller: _username,
            enabled: !_busy,
            autofocus: true,
            textInputAction: TextInputAction.next,
            style: TextStyle(color: AppColors.ink, fontSize: 13),
            cursorColor: AppColors.accent,
            decoration: _decoration('账号'),
            onSubmitted: (_) => _passwordFocus.requestFocus(),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _password,
            focusNode: _passwordFocus,
            enabled: !_busy,
            obscureText: true,
            style: TextStyle(color: AppColors.ink, fontSize: 13),
            cursorColor: AppColors.accent,
            decoration: _decoration('密码'),
            onSubmitted: (_) => _submit(),
          ),
          if (_error != null) ...<Widget>[
            const SizedBox(height: 10),
            Text(
              _error!,
              style: const TextStyle(color: Color(0xFFFF7A7A), fontSize: 12),
            ),
          ],
          const SizedBox(height: 18),
          Row(
            children: <Widget>[
              const Spacer(),
              GlassPill(
                height: 34,
                padding: const EdgeInsets.symmetric(horizontal: 18),
                onTap: _busy ? null : _submit,
                tint: _busy
                    ? AppColors.glass
                    : AppColors.accent.withValues(alpha: 0.85),
                child: Text(
                  _busy ? '登录中…' : '登录',
                  style: TextStyle(
                    color: _busy ? AppColors.inkSoft : Colors.white,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
