import 'package:material_ui/material_ui.dart';

import 'core/glass.dart';
import 'data/api.dart';
import 'data/settings.dart';
import 'features/desktop/desktop_screen.dart';

class LiquidHomeApp extends StatefulWidget {
  const LiquidHomeApp({super.key, this.api, this.touchSupported});

  /// 测试时可以注入预置登录态的 ApiClient。
  final ApiClient? api;

  /// 测试时可以强制指定是否支持触摸（默认按设备能力自动判断）。
  final bool? touchSupported;

  @override
  State<LiquidHomeApp> createState() => _LiquidHomeAppState();
}

class _LiquidHomeAppState extends State<LiquidHomeApp> {
  late final ApiClient _api = widget.api ?? ApiClient();
  late final SettingsStore _settings = SettingsStore(api: HttpSettingsApi(_api));

  @override
  void initState() {
    super.initState();
    // 先恢复本地 token（Web 存在 localStorage），再拉设置。
    _api.init().then((_) => _settings.load());
  }

  @override
  void dispose() {
    _settings.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _settings,
      builder: (BuildContext context, _) {
        final AppSettings s = _settings.value;
        AppColors.setLight(s.lightMode);
        final Brightness brightness = s.lightMode
            ? Brightness.light
            : Brightness.dark;
        final ColorScheme scheme = ColorScheme.fromSeed(
          seedColor: AppColors.accent,
          brightness: brightness,
        );

        return MaterialApp(
          title: 'Liquid Home',
          debugShowCheckedModeBanner: false,
          theme: ThemeData(
            useMaterial3: true,
            brightness: brightness,
            fontFamily: 'Roboto',
            fontFamilyFallback: const <String>[
              'PingFang SC',
              'Hiragino Sans GB',
              'Microsoft YaHei',
              'Noto Sans CJK SC',
              'sans-serif',
            ],
            colorScheme: scheme,
            scaffoldBackgroundColor: s.lightMode
                ? const Color(0xFFF2F4F8)
                : const Color(0xFF05070F),
            splashFactory: NoSplash.splashFactory,
            highlightColor: Colors.transparent,
            hoverColor: Colors.transparent,
            textSelectionTheme: TextSelectionThemeData(
              cursorColor: AppColors.accent,
              selectionColor: AppColors.accent.withValues(alpha: 0.30),
              selectionHandleColor: AppColors.accent,
            ),
            tooltipTheme: TooltipThemeData(
              decoration: BoxDecoration(
                color: s.lightMode
                    ? const Color(0xF2FFFFFF)
                    : const Color(0xE612131A),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: AppColors.stroke),
              ),
              textStyle: TextStyle(color: AppColors.ink, fontSize: 11),
            ),
          ),
          home: DesktopScreen(
            settings: _settings,
            api: _api,
            touchSupported: widget.touchSupported,
          ),
        );
      },
    );
  }
}
