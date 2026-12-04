import 'package:material_ui/material_ui.dart';

import '../../core/glass.dart';
import '../../data/models.dart';

/// 卡片设置：按类型返回要合并进 config 的字段。
Future<Map<String, String>?> showWidgetSettings(
  BuildContext context,
  WidgetBlock block,
) {
  switch (block.type) {
    case WidgetType.weather:
      return showGlassDialog<Map<String, String>>(
        context: context,
        maxWidth: 380,
        builder: (BuildContext context) => _WeatherSettings(block: block),
      );
    case WidgetType.clock:
    case WidgetType.calendar:
    case WidgetType.news:
      return Future<Map<String, String>?>.value(null);
  }
}

class _WeatherSettings extends StatefulWidget {
  const _WeatherSettings({required this.block});

  final WidgetBlock block;

  @override
  State<_WeatherSettings> createState() => _WeatherSettingsState();
}

class _WeatherSettingsState extends State<_WeatherSettings> {
  late final TextEditingController _city = TextEditingController(
    text: widget.block.config['city'] ?? '上海',
  );

  @override
  void dispose() {
    _city.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return _SettingsShell(
      title: '天气设置',
      onSave: () {
        final String city = _city.text.trim();
        if (city.isEmpty) return;
        Navigator.of(context).pop(<String, String>{'city': city});
      },
      children: <Widget>[
        const _SettingLabel('城市'),
        _SettingField(controller: _city, hint: '上海'),
        const SizedBox(height: 10),
        Text(
          '输入城市名，保存后自动获取实时天气。',
          style: TextStyle(
            color: AppColors.inkFaint,
            fontSize: 11,
            height: 1.6,
          ),
        ),
      ],
    );
  }
}

class _SettingsShell extends StatelessWidget {
  const _SettingsShell({
    required this.title,
    required this.children,
    required this.onSave,
  });

  final String title;
  final List<Widget> children;
  final VoidCallback onSave;

  @override
  Widget build(BuildContext context) {
    return GlassPanel(
      radius: 28,
      padding: const EdgeInsets.fromLTRB(22, 20, 22, 18),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              Text(
                title,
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
          ...children,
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
                onTap: onSave,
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
                    '保存',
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
}

class _SettingLabel extends StatelessWidget {
  const _SettingLabel(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: TextStyle(
        color: AppColors.inkFaint,
        fontSize: 11,
        letterSpacing: 0.4,
      ),
    );
  }
}

class _SettingField extends StatelessWidget {
  const _SettingField({required this.controller, required this.hint});

  final TextEditingController controller;
  final String hint;

  @override
  Widget build(BuildContext context) {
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
