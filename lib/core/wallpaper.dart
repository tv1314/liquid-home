import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show ImageFilter, TileMode;

import '../data/settings.dart';

import 'package:material_ui/material_ui.dart';

/// 一组壁纸配色：底色 + 若干光斑。
class WallpaperTheme {
  const WallpaperTheme({
    required this.name,
    required this.base,
    required this.blobs,
  });

  final String name;
  final List<Color> base;
  final List<Color> blobs;
}

const List<WallpaperTheme> wallpaperThemes = <WallpaperTheme>[
  WallpaperTheme(
    name: '极光',
    base: <Color>[Color(0xFF080B1A), Color(0xFF111532), Color(0xFF06070F)],
    blobs: <Color>[
      Color(0xFF5B6CFF),
      Color(0xFF22D3EE),
      Color(0xFFE879F9),
      Color(0xFFFBBF24),
    ],
  ),
  WallpaperTheme(
    name: '暮色',
    base: <Color>[Color(0xFF0B1020), Color(0xFF1A1035), Color(0xFF070611)],
    blobs: <Color>[
      Color(0xFF8B5CF6),
      Color(0xFF3B82F6),
      Color(0xFF06B6D4),
      Color(0xFFEC4899),
    ],
  ),
  WallpaperTheme(
    name: '青苔',
    base: <Color>[Color(0xFF06120F), Color(0xFF0C1F1B), Color(0xFF050A09)],
    blobs: <Color>[
      Color(0xFF10B981),
      Color(0xFF84CC16),
      Color(0xFF0EA5E9),
      Color(0xFFF59E0B),
    ],
  ),
  WallpaperTheme(
    name: '暖沙',
    base: <Color>[Color(0xFF120C08), Color(0xFF231407), Color(0xFF0A0705)],
    blobs: <Color>[
      Color(0xFFF97316),
      Color(0xFFEF4444),
      Color(0xFFA855F7),
      Color(0xFFFACC15),
    ],
  ),
];

/// 静态模糊光斑壁纸。
///
/// 之前用 42 秒循环动画 + `ImageFilter blur(90)` 挪动 4 个大光斑，
/// 每帧都要对整屏做一次大半径模糊，还会让上层所有 `BackdropFilter`
/// 玻璃面板重新采样，Web 上直接掉帧。这里改成绘制即静态的柔和径向
/// 渐变：视觉效果接近，但空闲时零重绘，玻璃面板只模糊一次。
class WallpaperBackground extends StatelessWidget {
  const WallpaperBackground({
    super.key,
    required this.index,
    this.customUrl,
    this.fit = WallpaperFit.cover,
    this.blur = 0,
    this.light = false,
  });

  final int index;
  final String? customUrl;
  final WallpaperFit fit;
  final double blur;
  final bool light;

  @override
  Widget build(BuildContext context) {
    final String? url = customUrl?.trim();
    if (url != null && url.isNotEmpty) {
      return RepaintBoundary(child: _customImage(context, url));
    }

    final WallpaperTheme theme =
        wallpaperThemes[index % wallpaperThemes.length];
    final List<Color> base = light
        ? theme.base
              .map((Color c) => Color.lerp(c, Colors.white, 0.74)!)
              .toList()
        : theme.base;
    final List<Color> blobs = light
        ? theme.blobs
              .map((Color c) => Color.lerp(c, Colors.white, 0.36)!)
              .toList()
        : theme.blobs;

    return RepaintBoundary(
      child: Stack(
        fit: StackFit.expand,
        children: <Widget>[
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: base,
              ),
            ),
          ),
          for (int i = 0; i < blobs.length; i++) _blob(context, blobs[i], i),
          // 顶部提亮 + 四周压暗，让玻璃面板的描边更明显。
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: Alignment(0, -0.9),
                radius: 1.4,
                colors: <Color>[Color(0x1AFFFFFF), Color(0x00000000)],
              ),
            ),
          ),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                radius: 1.1,
                colors: <Color>[
                  Colors.transparent,
                  (light ? Colors.black : const Color(0xFF04050B)).withValues(
                    alpha: light ? 0.16 : 0.55,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _customImage(BuildContext context, String url) {
    final BoxFit boxFit = switch (fit) {
      WallpaperFit.fill => BoxFit.fill,
      WallpaperFit.cover => BoxFit.cover,
      WallpaperFit.contain => BoxFit.contain,
      WallpaperFit.tile => BoxFit.none,
    };
    final ImageRepeat repeat = fit == WallpaperFit.tile
        ? ImageRepeat.repeat
        : ImageRepeat.noRepeat;
    final Uint8List? bytes = decodeDataUrl(url);
    Widget image = bytes != null
        ? Image.memory(
            bytes,
            fit: boxFit,
            repeat: repeat,
            errorBuilder: (
              BuildContext context,
              Object error,
              StackTrace? stack,
            ) => const SizedBox.shrink(),
          )
        : Image.network(
            url,
            fit: boxFit,
            repeat: repeat,
            errorBuilder: (
              BuildContext context,
              Object error,
              StackTrace? stack,
            ) => const SizedBox.shrink(),
          );
    if (blur > 0) {
      // 模糊会采样图片外侧：把画面放大一点并裁掉，避免四边出现半透明/白框；
      // 放大尺寸按模糊半径留出 3σ 的余量。
      final Size screen = MediaQuery.sizeOf(context);
      final double pad = blur * 3;
      image = Transform.scale(
        scaleX: 1 + (pad * 2) / math.max(1, screen.width),
        scaleY: 1 + (pad * 2) / math.max(1, screen.height),
        child: ImageFiltered(
          imageFilter: ImageFilter.blur(
            sigmaX: blur,
            sigmaY: blur,
            tileMode: TileMode.clamp,
          ),
          child: image,
        ),
      );
    }
    return Stack(
      fit: StackFit.expand,
      children: <Widget>[
        ColoredBox(color: light ? const Color(0xFFF2F4F8) : Colors.black),
        ClipRect(child: image),
        // 平铺失败或图片未加载时，保持一层底色，避免纯白/纯黑闪一下。
        if (light)
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                radius: 1.2,
                colors: <Color>[Color(0x00FFFFFF), Color(0x33000000)],
              ),
            ),
          ),
      ],
    );
  }

  Widget _blob(BuildContext context, Color color, int index) {
    const List<double> sizes = <double>[0.62, 0.55, 0.48, 0.40];
    const List<Offset> centers = <Offset>[
      Offset(0.45, 0.50),
      Offset(0.60, 0.40),
      Offset(0.30, 0.72),
      Offset(0.78, 0.76),
    ];
    final Size size = MediaQuery.sizeOf(context);
    final double diameter = math.max(size.width, size.height) * sizes[index];
    final Offset center = Offset(
      size.width * centers[index].dx,
      size.height * centers[index].dy,
    );

    return Positioned(
      left: center.dx - diameter / 2,
      top: center.dy - diameter / 2,
      width: diameter,
      height: diameter,
      child: DecoratedBox(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: RadialGradient(
            colors: <Color>[
              color.withValues(alpha: index == 3 ? 0.26 : 0.42),
              color.withValues(alpha: 0.14),
              color.withValues(alpha: 0),
            ],
            stops: const <double>[0, 0.55, 1],
          ),
        ),
      ),
    );
  }
}
