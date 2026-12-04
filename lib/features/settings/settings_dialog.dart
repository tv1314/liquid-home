import 'package:material_ui/material_ui.dart';

import '../../core/glass.dart';
import '../../core/image_picker.dart';
import '../../core/wallpaper.dart';
import '../../data/api.dart';
import '../../data/settings.dart';

/// 设置面板：Tab 分为 个人设置 / 外观设置 / 壁纸设置，方便继续加 tab。
Future<void> showSettingsDialog(
  BuildContext context,
  SettingsStore store,
  ApiClient api,
) {
  return showGlassDialog<void>(
    context: context,
    maxWidth: 580,
    builder: (BuildContext context) => _SettingsDialog(store: store, api: api),
  );
}

class _SettingsDialog extends StatefulWidget {
  const _SettingsDialog({required this.store, required this.api});

  final SettingsStore store;
  final ApiClient api;

  @override
  State<_SettingsDialog> createState() => _SettingsDialogState();
}

class _SettingsDialogState extends State<_SettingsDialog> {
  late final TextEditingController _url = TextEditingController(
    text: widget.store.value.customWallpaperUrl ?? '',
  );
  late final TextEditingController _nickname = TextEditingController(
    text: widget.store.value.nickname,
  );
  int _tab = 0;
  bool _busy = false;
  bool _accountBusy = false;

  late final TextEditingController _username = TextEditingController(
    text: '${widget.api.user?['username'] ?? ''}',
  );
  final TextEditingController _currentPassword = TextEditingController();
  final TextEditingController _newPassword = TextEditingController();

  static const List<String> _tabs = <String>['个人设置', '偏好设置', '外观设置'];

  void _update(AppSettings next) {
    widget.store.update(next);
    setState(() {});
  }

  Future<void> _pickAvatar() => _uploadImage(avatar: true);

  Future<void> _pickWallpaper() => _uploadImage(avatar: false);

  /// 选图 → `POST /api/uploads` → 把返回的 URL 写进设置。
  Future<void> _uploadImage({required bool avatar}) async {
    if (_busy) return;
    final PickedImage? picked = await pickImage();
    if (picked == null) return;
    final int limit = avatar ? 2 * 1024 * 1024 : 8 * 1024 * 1024;
    if (picked.bytes.length > limit) {
      _snack(avatar ? '头像需小于 2MB' : '壁纸需小于 8MB');
      return;
    }
    setState(() => _busy = true);
    try {
      final Map<String, dynamic> result = await widget.api.upload(
        purpose: avatar ? 'avatar' : 'wallpaper',
        bytes: picked.bytes,
        filename: picked.name,
      );
      final String url = '${result['url'] ?? ''}';
      if (url.isEmpty) {
        _snack('上传失败：返回地址为空');
        return;
      }
      _update(
        avatar
            ? widget.store.value.copyWith(avatarImage: url)
            : widget.store.value.copyWith(customWallpaperUrl: url),
      );
      _snack(avatar ? '头像已更新' : '壁纸已上传');
    } on ApiException catch (error) {
      if (error.status == 413) {
        _snack(avatar ? '头像需小于 2MB' : '壁纸需小于 8MB');
      } else if (error.isUnauthorized) {
        _snack('登录已过期，请重新登录');
      } else {
        _snack(error.message);
      }
    } catch (_) {
      _snack('上传失败，请稍后重试');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _snack(String text) {
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(text), duration: const Duration(seconds: 2)),
    );
  }

  @override
  void dispose() {
    _url.dispose();
    _nickname.dispose();
    _username.dispose();
    _currentPassword.dispose();
    _newPassword.dispose();
    super.dispose();
  }

  Future<void> _saveAccount() async {
    if (_accountBusy) return;
    final String username = _username.text.trim();
    final String current = _currentPassword.text;
    final String password = _newPassword.text;
    if (username.isEmpty) {
      _snack('请输入账号');
      return;
    }
    if (current.isEmpty) {
      _snack('请输入当前密码');
      return;
    }
    if (password.isNotEmpty && password.length < 6) {
      _snack('新密码至少 6 位');
      return;
    }
    setState(() => _accountBusy = true);
    try {
      await widget.api.updateAccount(
        username: username,
        password: password.isEmpty ? null : password,
        currentPassword: current,
      );
      _currentPassword.clear();
      _newPassword.clear();
      _snack('账号信息已更新');
    } on ApiException catch (error) {
      _snack(error.message);
    } catch (_) {
      _snack('修改失败，请稍后重试');
    } finally {
      if (mounted) setState(() => _accountBusy = false);
    }
  }

  InputDecoration _decoration(String hint) => InputDecoration(
    isDense: true,
    filled: true,
    fillColor: AppColors.glassStrong,
    hintText: hint,
    hintStyle: TextStyle(color: AppColors.inkFaint, fontSize: 12),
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
    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
  );

  Widget _field(
    TextEditingController controller,
    String hint, {
    bool obscure = false,
  }) {
    return TextField(
      controller: controller,
      obscureText: obscure,
      style: TextStyle(color: AppColors.ink, fontSize: 13),
      cursorColor: AppColors.accent,
      decoration: _decoration(hint),
    );
  }

  @override
  Widget build(BuildContext context) {
    // 主题色是全局静态的：弹窗必须跟着设置一起重建并先刷新色板，
    // 否则切浅色时会用旧颜色渲染一帧，看起来“没反应过来”。
    return AnimatedBuilder(
      animation: widget.store,
      builder: (BuildContext context, _) {
        AppColors.setLight(widget.store.value.lightMode);
        return _buildPanel(widget.store.value);
      },
    );
  }

  Widget _buildPanel(AppSettings s) {
    final double maxH = MediaQuery.sizeOf(context).height;
    return GlassPanel(
      radius: 30,
      padding: const EdgeInsets.fromLTRB(22, 18, 22, 16),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: 528, maxHeight: maxH * 0.84),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            GlassDialogHeader(
              title: '设置',
              subtitle: '外观、壁纸与个人偏好',
              trailing: GlassIconButton(
                icon: Icons.close_rounded,
                size: 30,
                iconSize: 15,
                onTap: () => Navigator.of(context).pop(),
              ),
            ),
            const SizedBox(height: 14),
            _TabBar(
              tabs: _tabs,
              current: _tab,
              onChanged: (int i) => setState(() => _tab = i),
            ),
            const SizedBox(height: 14),
            ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: 290,
                maxHeight: maxH * 0.52,
              ),
              child: SingleChildScrollView(
                child: switch (_tab) {
                  1 => _preferences(s),
                  2 => _appearance(s),
                  _ => _personal(s),
                },
              ),
            ),
            const SizedBox(height: 10),
            Align(
              alignment: Alignment.centerRight,
              child: GlassPill(
                onTap: () => Navigator.of(context).pop(),
                child: Text(
                  '完成',
                  style: TextStyle(color: AppColors.ink, fontSize: 13),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // Tab 内容
  // ---------------------------------------------------------------------------

  Widget _personal(AppSettings s) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        _Card(
          children: <Widget>[
            _RowLabel(title: '头像'),
            const SizedBox(height: 10),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: <Widget>[
                for (int i = 0; i < avatarGradients.length; i++)
                  Pressable(
                    onTap: () => _update(
                      widget.store.value.copyWith(
                        avatarIndex: i,
                        clearAvatarImage: true,
                      ),
                    ),
                    child: Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: avatarGradients[i],
                        ),
                        border: Border.all(
                          color: s.avatarIndex == i && s.avatarImage == null
                              ? AppColors.accent
                              : AppColors.stroke,
                          width: s.avatarIndex == i && s.avatarImage == null
                              ? 2
                              : 1,
                        ),
                      ),
                      child: s.avatarIndex == i && s.avatarImage == null
                          ? const Icon(
                              Icons.check_rounded,
                              size: 16,
                              color: Colors.white,
                            )
                          : null,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            Row(
              children: <Widget>[
                _Choice(
                  label: '上传图片',
                  icon: Icons.image_outlined,
                  selected: s.avatarImage != null,
                  onTap: _pickAvatar,
                ),
                if (s.avatarImage != null) ...<Widget>[
                  const SizedBox(width: 8),
                  _Choice(
                    label: '恢复默认',
                    selected: false,
                    onTap: () => _update(
                      widget.store.value.copyWith(clearAvatarImage: true),
                    ),
                  ),
                ],
              ],
            ),
          ],
        ),
        const SizedBox(height: 12),
        _Card(
          children: <Widget>[
            _RowLabel(title: '昵称'),
            const SizedBox(height: 10),
            TextField(
              controller: _nickname,
              key: const ValueKey<String>('nickname-field'),
              style: TextStyle(color: AppColors.ink, fontSize: 13),
              cursorColor: AppColors.accent,
              decoration: _decoration('管理员'),
              onChanged: (String v) =>
                  _update(widget.store.value.copyWith(nickname: v)),
            ),
          ],
        ),
        const SizedBox(height: 12),
        _Card(
          children: <Widget>[
            _RowLabel(title: '账号', subtitle: '用于登录'),
            const SizedBox(height: 10),
            _field(_username, '账号'),
            const SizedBox(height: 8),
            _field(_currentPassword, '当前密码', obscure: true),
            const SizedBox(height: 8),
            _field(_newPassword, '新密码（留空只改账号）', obscure: true),
            const SizedBox(height: 10),
            Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    '改密后其它设备需重新登录',
                    style: TextStyle(color: AppColors.inkFaint, fontSize: 11),
                  ),
                ),
                GlassPill(
                  height: 32,
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  onTap: _accountBusy ? null : _saveAccount,
                  child: Text(
                    _accountBusy ? '保存中…' : '保存',
                    style: TextStyle(
                      color: _accountBusy ? AppColors.inkFaint : AppColors.ink,
                      fontSize: 12,
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ],
    );
  }

  Widget _preferences(AppSettings s) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        _Card(
          children: <Widget>[
            _SwitchRow(
              title: '显示搜索框',
              value: s.showSearch,
              onChanged: (bool v) =>
                  _update(widget.store.value.copyWith(showSearch: v)),
            ),
          ],
        ),
        const SizedBox(height: 12),
        _Card(
          children: <Widget>[
            _RowLabel(title: '搜索引擎'),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                for (final (String key, String label)
                    in const <(String, String)>[
                      ('bing', '必应'),
                      ('baidu', '百度'),
                      ('google', 'Google'),
                    ])
                  _Choice(
                    label: label,
                    selected: s.searchEngine == key,
                    onTap: () =>
                        _update(widget.store.value.copyWith(searchEngine: key)),
                  ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 12),
        _Card(
          children: <Widget>[
            _SwitchRow(
              title: '显示日期胶囊',
              value: s.showDatePill,
              onChanged: (bool v) =>
                  _update(widget.store.value.copyWith(showDatePill: v)),
            ),
          ],
        ),
      ],
    );
  }

  Widget _appearance(AppSettings s) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        _Card(
          children: <Widget>[
            _RowLabel(title: '主题'),
            const SizedBox(height: 10),
            Row(
              children: <Widget>[
                _Choice(
                  label: '深色',
                  icon: Icons.dark_mode_outlined,
                  selected: !s.lightMode,
                  onTap: () => _update(s.copyWith(lightMode: false)),
                ),
                const SizedBox(width: 8),
                _Choice(
                  label: '浅色',
                  icon: Icons.light_mode_outlined,
                  selected: s.lightMode,
                  onTap: () => _update(s.copyWith(lightMode: true)),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 12),
        _wallpaper(s),
      ],
    );
  }

  Widget _wallpaper(AppSettings s) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        _Card(
          children: <Widget>[
            _RowLabel(title: '预设壁纸'),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                for (int i = 0; i < wallpaperThemes.length; i++)
                  _WallpaperChip(
                    name: wallpaperThemes[i].name,
                    colors: wallpaperThemes[i].base,
                    selected:
                        s.customWallpaperUrl == null && s.wallpaperIndex == i,
                    onTap: () => _update(
                      s.copyWith(wallpaperIndex: i, clearCustomWallpaper: true),
                    ),
                  ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 12),
        _Card(
          children: <Widget>[
            _RowLabel(title: '自定义图片', subtitle: 'png / jpeg / webp，≤8MB'),
            const SizedBox(height: 10),
            TextField(
              controller: _url,
              style: TextStyle(color: AppColors.ink, fontSize: 13),
              cursorColor: AppColors.accent,
              decoration: InputDecoration(
                isDense: true,
                filled: true,
                fillColor: AppColors.glassStrong,
                hintText: 'https://…/wallpaper.jpg',
                hintStyle: TextStyle(color: AppColors.inkFaint, fontSize: 12),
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
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
              ),
              onSubmitted: (String value) =>
                  _update(s.copyWith(customWallpaperUrl: value.trim())),
            ),
            const SizedBox(height: 8),
            Row(
              children: <Widget>[
                _Choice(
                  label: '应用图片',
                  selected: s.customWallpaperUrl != null,
                  onTap: () {
                    final String url = _url.text.trim();
                    if (url.isEmpty) return;
                    _update(s.copyWith(customWallpaperUrl: url));
                  },
                ),
                const SizedBox(width: 8),
                _Choice(
                  label: _busy ? '上传中…' : '上传图片',
                  icon: Icons.image_outlined,
                  selected: false,
                  onTap: _busy ? () {} : _pickWallpaper,
                ),
                const SizedBox(width: 8),
                _Choice(
                  label: '清除自定义',
                  selected: false,
                  onTap: () {
                    _url.clear();
                    _update(s.copyWith(clearCustomWallpaper: true));
                  },
                ),
              ],
            ),
            const SizedBox(height: 16),
            _RowLabel(title: '图片缩放'),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: <Widget>[
                for (final WallpaperFit fit in WallpaperFit.values)
                  _Choice(
                    label: fit.label,
                    selected: s.wallpaperFit == fit,
                    onTap: () => _update(s.copyWith(wallpaperFit: fit)),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            Row(
              children: <Widget>[
                Expanded(child: _RowLabel(title: '背景模糊')),
                Text(
                  s.wallpaperBlur.round() > 0
                      ? '${s.wallpaperBlur.round()}px'
                      : '关闭',
                  style: TextStyle(color: AppColors.inkSoft, fontSize: 12),
                ),
              ],
            ),
            Slider(
              value: s.wallpaperBlur.clamp(0, 24),
              min: 0,
              max: 24,
              divisions: 12,
              activeColor: AppColors.accent,
              label: '${s.wallpaperBlur.round()}px',
              onChanged: (double v) => _update(s.copyWith(wallpaperBlur: v)),
            ),
          ],
        ),
      ],
    );
  }
}

/// 顶部 Tab 栏。
class _TabBar extends StatelessWidget {
  const _TabBar({
    required this.tabs,
    required this.current,
    required this.onChanged,
  });

  final List<String> tabs;
  final int current;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.stroke),
      ),
      child: Row(
        children: <Widget>[
          for (int i = 0; i < tabs.length; i++)
            Expanded(
              child: Pressable(
                onTap: () => onChanged(i),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  height: 32,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: i == current ? AppColors.accent : Colors.transparent,
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: Text(
                    tabs[i],
                    style: TextStyle(
                      color: i == current ? Colors.white : AppColors.inkSoft,
                      fontSize: 12.5,
                      fontWeight: i == current
                          ? FontWeight.w600
                          : FontWeight.w500,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Tab 内容卡片。
class _Card extends StatelessWidget {
  const _Card({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.stroke),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: children,
      ),
    );
  }
}

class _RowLabel extends StatelessWidget {
  const _RowLabel({required this.title, this.subtitle});

  final String title;
  final String? subtitle;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Text(
          title,
          style: TextStyle(
            color: AppColors.ink,
            fontSize: 13,
            fontWeight: FontWeight.w500,
          ),
        ),
        if (subtitle != null) ...<Widget>[
          const SizedBox(height: 2),
          Text(
            subtitle!,
            style: TextStyle(color: AppColors.inkFaint, fontSize: 11),
          ),
        ],
      ],
    );
  }
}

class _Choice extends StatelessWidget {
  const _Choice({
    required this.label,
    required this.selected,
    required this.onTap,
    this.icon,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    return Pressable(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: selected
              ? AppColors.accent.withValues(alpha: 0.18)
              : AppColors.glassStrong,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected ? AppColors.accent : AppColors.stroke,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            if (icon != null) ...<Widget>[
              Icon(
                icon,
                size: 14,
                color: selected ? AppColors.accent : AppColors.inkSoft,
              ),
              const SizedBox(width: 6),
            ],
            Text(
              label,
              style: TextStyle(
                color: selected ? AppColors.ink : AppColors.inkSoft,
                fontSize: 12.5,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _WallpaperChip extends StatelessWidget {
  const _WallpaperChip({
    required this.name,
    required this.colors,
    required this.selected,
    required this.onTap,
  });

  final String name;
  final List<Color> colors;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Pressable(
      onTap: onTap,
      child: Container(
        width: 76,
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: selected ? AppColors.accent : AppColors.stroke,
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Container(
              height: 44,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(8),
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: colors,
                ),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              name,
              style: TextStyle(color: AppColors.inkSoft, fontSize: 10.5),
            ),
          ],
        ),
      ),
    );
  }
}

class _SwitchRow extends StatelessWidget {
  const _SwitchRow({
    required this.title,
    required this.value,
    required this.onChanged,
  });

  final String title;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: <Widget>[
        Expanded(
          child: _RowLabel(title: title),
        ),
        Switch(
          value: value,
          onChanged: onChanged,
          activeThumbColor: Colors.white,
          activeTrackColor: AppColors.accent,
          inactiveThumbColor: AppColors.isLight
              ? const Color(0xFF8A93A6)
              : Colors.white70,
          inactiveTrackColor: AppColors.glassStrong,
        ),
      ],
    );
  }
}
