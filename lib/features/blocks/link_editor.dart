import 'package:material_ui/material_ui.dart';

import '../../core/glass.dart';
import '../../data/models.dart';

/// 快捷方式编辑结果。
class LinkDraft {
  const LinkDraft({
    required this.name,
    required this.url,
    required this.openMode,
    required this.iconMode,
  });

  final String name;
  final String url;
  final OpenMode openMode;
  final IconMode iconMode;
}

/// 新建 / 编辑 URL 快捷方式。
Future<LinkDraft?> showLinkEditor(
  BuildContext context, {
  DesktopItem? initial,
}) {
  return showGlassDialog<LinkDraft>(
    context: context,
    maxWidth: 440,
    builder: (BuildContext context) => _LinkEditor(initial: initial),
  );
}

class _LinkEditor extends StatefulWidget {
  const _LinkEditor({this.initial});

  final DesktopItem? initial;

  @override
  State<_LinkEditor> createState() => _LinkEditorState();
}

class _LinkEditorState extends State<_LinkEditor> {
  late final TextEditingController _name = TextEditingController(
    text: widget.initial?.name ?? '',
  );
  late final TextEditingController _url = TextEditingController(
    text: widget.initial?.url ?? '',
  );
  late OpenMode _open = widget.initial?.openMode ?? OpenMode.newTab;
  late IconMode _icon = widget.initial?.iconMode == IconMode.letter
      ? IconMode.letter
      : IconMode.favicon;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    _url.dispose();
    super.dispose();
  }

  void _save() {
    final String url = _url.text.trim();
    if (url.isEmpty) {
      setState(() => _error = '网址不能为空');
      return;
    }
    Navigator.of(context).pop(
      LinkDraft(
        name: _name.text.trim(),
        url: url,
        openMode: _open,
        iconMode: _icon,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bool editing = widget.initial != null;
    return GlassPanel(
      radius: 30,
      padding: const EdgeInsets.fromLTRB(22, 20, 22, 18),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Icon(
                editing ? Icons.edit_rounded : Icons.add_link_rounded,
                size: 16,
                color: AppColors.inkSoft,
              ),
              const SizedBox(width: 8),
              Text(
                editing ? '编辑快捷方式' : '添加快捷方式',
                style: TextStyle(
                  color: AppColors.ink,
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const Spacer(),
              GlassIconButton(
                icon: Icons.close_rounded,
                size: 28,
                iconSize: 14,
                onTap: () => Navigator.of(context).pop(),
              ),
            ],
          ),
          const SizedBox(height: 18),
          _label('网址'),
          _field(
            controller: _url,
            hint: 'github.com 或 https://…',
            keyboardType: TextInputType.url,
          ),
          if (_error != null) ...<Widget>[
            const SizedBox(height: 6),
            Text(
              _error!,
              style: TextStyle(color: AppColors.danger, fontSize: 11),
            ),
          ],
          const SizedBox(height: 14),
          _label('名称'),
          _field(controller: _name, hint: '留空则使用域名'),
          const SizedBox(height: 16),
          _label('打开方式'),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              for (final OpenMode mode in OpenMode.values) ...<Widget>[
                _Choice(
                  label: mode.label,
                  selected: _open == mode,
                  onTap: () => setState(() => _open = mode),
                ),
                const SizedBox(width: 8),
              ],
            ],
          ),
          const SizedBox(height: 16),
          _label('图标'),
          const SizedBox(height: 8),
          Row(
            children: <Widget>[
              _Choice(
                label: '自动抓取网站图标',
                selected: _icon == IconMode.favicon,
                onTap: () => setState(() => _icon = IconMode.favicon),
              ),
              const SizedBox(width: 8),
              _Choice(
                label: '纯色首字',
                selected: _icon == IconMode.letter,
                onTap: () => setState(() => _icon = IconMode.letter),
              ),
            ],
          ),
          const SizedBox(height: 20),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: <Widget>[
              Pressable(
                onTap: () => Navigator.of(context).pop(),
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                  child: Text(
                    '取消',
                    style: TextStyle(color: AppColors.inkFaint, fontSize: 13),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Pressable(
                onTap: _save,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 18,
                    vertical: 9,
                  ),
                  decoration: BoxDecoration(
                    color: AppColors.accent,
                    borderRadius: BorderRadius.circular(13),
                  ),
                  child: Text(
                    editing ? '保存' : '添加',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _label(String text) => Text(
    text,
    style: TextStyle(
      color: AppColors.inkFaint,
      fontSize: 11,
      letterSpacing: 0.4,
    ),
  );

  Widget _field({
    required TextEditingController controller,
    required String hint,
    TextInputType? keyboardType,
  }) {
    return Container(
      margin: const EdgeInsets.only(top: 6),
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.09),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.stroke),
      ),
      child: TextField(
        controller: controller,
        keyboardType: keyboardType,
        style: TextStyle(color: AppColors.ink, fontSize: 13.5),
        cursorColor: AppColors.accent,
        decoration: InputDecoration(
          border: InputBorder.none,
          isDense: true,
          contentPadding: const EdgeInsets.symmetric(vertical: 12),
          hintText: hint,
          hintStyle: TextStyle(color: AppColors.inkFaint, fontSize: 12.5),
        ),
      ),
    );
  }
}

class _Choice extends StatelessWidget {
  const _Choice({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Pressable(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: selected
              ? AppColors.accent.withValues(alpha: 0.22)
              : Colors.white.withValues(alpha: 0.07),
          borderRadius: BorderRadius.circular(11),
          border: Border.all(
            color: selected ? AppColors.accent : AppColors.stroke,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: selected ? AppColors.ink : AppColors.inkSoft,
            fontSize: 12,
          ),
        ),
      ),
    );
  }
}
