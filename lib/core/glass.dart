import 'dart:ui';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// 全局视觉常量，整体对齐 iOS 26 Liquid Glass：
/// 高模糊、低对比白膜、细描边、大圆角、柔和外阴影。
class AppColors {
  const AppColors._();

  /// 由设置驱动：浅色模式时文字、玻璃底、描边整体切换。
  /// 注意：下面这些颜色是 getter，不能再放进 const 构造里。
  static bool _light = false;
  static bool get isLight => _light;
  static void setLight(bool value) => _light = value;

  static const Color accent = Color(0xFF0A84FF);
  static const Color accentSoft = Color(0x330A84FF);

  static Color get ink =>
      _light ? const Color(0xFF0E1118) : const Color(0xFFF6F8FF);
  static Color get inkSoft =>
      _light ? const Color(0xFF3D4658) : const Color(0xC7F6F8FF);
  static Color get inkFaint =>
      _light ? const Color(0xFF667085) : const Color(0xA8F6F8FF);

  // Web 上 BackdropFilter 常拿不到稳定的背景采样，纯白 12% 会让背后图标透上来，
  // 因此这里垫一层深色底，模糊只当锦上添花。浅色模式则用高不透明白底压住壁纸。
  static Color get glass =>
      _light ? const Color(0xFAFFFFFF) : const Color(0xC7121520);
  static Color get glassSolid =>
      _light ? const Color(0xFFFFFFFF) : const Color(0xFF12141F);
  static Color get glassStrong =>
      _light ? const Color(0x14101828) : const Color(0x2EFFFFFF);
  static Color get stroke =>
      _light ? const Color(0x24101828) : const Color(0x2EFFFFFF);
  static Color get strokeStrong =>
      _light ? const Color(0x3D101828) : const Color(0x4DFFFFFF);
  static const Color danger = Color(0xFFFF6B6B);
  static Color get scrim =>
      _light ? const Color(0x80101828) : const Color(0xB805070F);

  /// 次级面板（设置分组、列表块）的底色：浅色下是纯白卡片，深色下是微量白膜。
  static Color get surface =>
      _light ? const Color(0xFFF4F6FA) : const Color(0x14FFFFFF);

  /// 面板/卡片投影：浅色下用淡淡的灰影，避免深色阴影显脏。
  static Color get shadow =>
      _light ? const Color(0x24101828) : const Color(0x4D05070F);

  /// 图标、便签等小元素的投影。
  static Color get shadowSoft =>
      _light ? const Color(0x22101828) : const Color(0x3805070F);

  /// 玻璃边缘的高光：浅色下几乎不可见。
  static Color get edgeHighlight =>
      _light ? const Color(0x66FFFFFF) : const Color(0x0DFFFFFF);

  /// 便签预设色（低饱和、半透明）。
  static const List<Color> noteColors = <Color>[
    Color(0xFFF7DE8B),
    Color(0xFF9BE3B8),
    Color(0xFFF6A8C0),
    Color(0xFF9FC5FF),
    Color(0xFFC3AEFF),
    Color(0xFFF7B98D),
    Color(0xFFF0F1F6),
    Color(0xFF3A3A44),
  ];
}

/// 弹层作用域：给 Overlay / Dialog 里的内容补上 Material 与正常文字样式。
///
/// 不包这一层时，[Text] 会继承 `WidgetsApp` 根部的 `_errorTextStyle`，
/// 表现为每个字下面出现黄绿色双下划线。
/// 给浮层（自定义 OverlayEntry、SnackBar 等）提供 Material 与默认文字样式。
///
/// 缺了这层，`Text` 会落到 Flutter 的 fallback 样式：红字 + 黄色双下划线。
class GlassTextScope extends StatelessWidget {
  const GlassTextScope({super.key, required this.child, this.style});

  final Widget child;
  final TextStyle? style;

  static TextStyle get defaultStyle => TextStyle(
    color: AppColors.ink,
    fontSize: 13,
    decoration: TextDecoration.none,
    decorationColor: Colors.transparent,
    fontFamilyFallback: <String>[
      'PingFang SC',
      'Microsoft YaHei',
      'Noto Sans SC',
    ],
  );

  @override
  Widget build(BuildContext context) {
    return Material(
      type: MaterialType.transparency,
      child: DefaultTextStyle(style: style ?? defaultStyle, child: child),
    );
  }
}

class GlassScope extends StatelessWidget {
  const GlassScope({super.key, required this.child, this.solid = true});

  final Widget child;
  final bool solid;

  @override
  Widget build(BuildContext context) {
    return GlassTextScope(
      child: GlassSurface(solid: solid, child: child),
    );
  }
}

/// 标记当前子树里的玻璃面板必须使用不透明底色（菜单、弹窗用）。
class GlassSurface extends InheritedWidget {
  const GlassSurface({super.key, required this.solid, required super.child});

  final bool solid;

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<GlassSurface>()?.solid ??
      false;

  @override
  bool updateShouldNotify(GlassSurface oldWidget) => oldWidget.solid != solid;
}

/// 玻璃面板：模糊背景 + 白膜 + 描边 + 双层阴影。
class GlassPanel extends StatelessWidget {
  const GlassPanel({
    super.key,
    required this.child,
    this.radius = 28,
    this.blur = 26,
    this.tint,
    this.padding,
    this.border = true,
    this.shadow = true,
    this.margin,
  });

  final Widget child;
  final double radius;
  final double blur;
  final Color? tint;
  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry? margin;
  final bool border;
  final bool shadow;

  @override
  Widget build(BuildContext context) {
    final bool solid = GlassSurface.of(context);
    final Color base = tint ?? (solid ? AppColors.glassSolid : AppColors.glass);
    final BorderRadius r = BorderRadius.circular(radius);

    final Widget surface = Container(
      padding: padding,
      decoration: BoxDecoration(
        borderRadius: r,
        color: base,
        border: border ? Border.all(color: AppColors.stroke) : null,
        // 弹层用实色底，不再叠半透明白膜，避免看起来「透」。
        // 底色透明时也不叠这层膜，保持完全透明。
        gradient: solid || base.a == 0
            ? null
            : LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: <Color>[
                  Colors.white.withValues(alpha: 0.10),
                  Colors.white.withValues(alpha: 0.02),
                ],
              ),
      ),
      child: child,
    );

    return Padding(
      padding: margin ?? EdgeInsets.zero,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: r,
          boxShadow: shadow
              ? <BoxShadow>[
                  BoxShadow(
                    color: AppColors.shadow,
                    blurRadius: AppColors.isLight ? 26 : 34,
                    offset: const Offset(0, 16),
                  ),
                  BoxShadow(
                    color: AppColors.edgeHighlight,
                    blurRadius: 0,
                    offset: const Offset(0, 1),
                  ),
                ]
              : null,
        ),
        child: ClipRRect(
          borderRadius: r,
          // 不透明的弹层/菜单再叠一层模糊毫无意义，还会多一次 saveLayer。
          child: solid || blur <= 0
              ? surface
              : BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: blur, sigmaY: blur),
                  child: surface,
                ),
        ),
      ),
    );
  }
}

/// 胶囊形玻璃条，用于顶栏、页码、标签。
class GlassPill extends StatelessWidget {
  const GlassPill({
    super.key,
    required this.child,
    this.height = 40,
    this.padding = const EdgeInsets.symmetric(horizontal: 16),
    this.onTap,
    this.tint,
  });

  final Widget child;
  final double height;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onTap;
  final Color? tint;

  @override
  Widget build(BuildContext context) {
    final Widget pill = ClipRRect(
      borderRadius: BorderRadius.circular(height / 2),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 22, sigmaY: 22),
        child: Container(
          height: height,
          padding: padding,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(height / 2),
            color: tint ?? AppColors.glass,
            border: Border.all(color: AppColors.stroke),
          ),
          child: Center(widthFactor: 1, child: child),
        ),
      ),
    );
    if (onTap == null) return pill;
    return Pressable(onTap: onTap, child: pill);
  }
}

/// 按压回弹手势包装：模拟 iOS 的轻微缩放反馈。
class Pressable extends StatefulWidget {
  const Pressable({
    super.key,
    required this.child,
    this.onTap,
    this.onSecondaryTap,
    this.onLongPress,
    this.scale = 0.95,
    this.cursor = SystemMouseCursors.click,
  });

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onSecondaryTap;
  final VoidCallback? onLongPress;
  final double scale;
  final MouseCursor cursor;

  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable> {
  bool _down = false;

  void _set(bool value) {
    if (_down == value) return;
    setState(() => _down = value);
  }

  @override
  Widget build(BuildContext context) {
    // 只在按下时创建缩放图层。静止态不加 Transform，
    // 否则 Web 端这些图层会被错误地合成到弹窗之上。
    final Widget content = _down
        ? Transform.scale(scale: widget.scale, child: widget.child)
        : widget.child;
    return MouseRegion(
      cursor: widget.cursor,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => _set(true),
        onTapUp: (_) => _set(false),
        onTapCancel: () => _set(false),
        onTap: widget.onTap,
        onSecondaryTap: widget.onSecondaryTap,
        onLongPress: widget.onLongPress,
        child: content,
      ),
    );
  }
}

/// 圆形玻璃图标按钮。
class GlassIconButton extends StatelessWidget {
  const GlassIconButton({
    super.key,
    required this.icon,
    this.size = 40,
    this.iconSize = 18,
    this.onTap,
    this.tooltip,
    this.highlight = false,
  });

  final IconData icon;
  final double size;
  final double iconSize;
  final VoidCallback? onTap;
  final String? tooltip;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    final Widget button = ClipRRect(
      borderRadius: BorderRadius.circular(size),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 20, sigmaY: 20),
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: highlight ? AppColors.accentSoft : AppColors.glass,
            border: Border.all(color: AppColors.stroke),
          ),
          child: Icon(
            icon,
            size: iconSize,
            color: highlight ? AppColors.accent : AppColors.inkSoft,
          ),
        ),
      ),
    );
    final Widget wrapped = onTap == null
        ? button
        : Pressable(onTap: onTap, child: button);
    return tooltip == null
        ? wrapped
        : Tooltip(message: tooltip!, child: wrapped);
  }
}

/// 统一的玻璃弹窗：遮罩 + 缩放淡入。
Future<T?> showGlassDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  double maxWidth = 460,
  Offset? anchor,
}) {
  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: true,
    barrierLabel: 'dialog',
    barrierColor: AppColors.scrim,
    transitionDuration: const Duration(milliseconds: 260),
    pageBuilder: (BuildContext dialogContext, _, _) {
      final Size screen = MediaQuery.sizeOf(dialogContext);
      final Widget content = ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: maxWidth,
          maxHeight: screen.height * 0.86,
        ),
        child: builder(dialogContext),
      );
      return GlassScope(
        child: Focus(
          autofocus: true,
          onKeyEvent: (FocusNode node, KeyEvent event) {
            if (event is KeyDownEvent &&
                event.logicalKey == LogicalKeyboardKey.escape) {
              Navigator.of(dialogContext).maybePop();
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          },
          child: anchor == null
              ? Center(child: content)
              : CustomSingleChildLayout(
                  delegate: _AnchorLayout(
                    anchor: anchor,
                    maxWidth: maxWidth,
                    maxHeight: screen.height * 0.86,
                  ),
                  child: content,
                ),
        ),
      );
    },
    transitionBuilder: (_, Animation<double> animation, _, Widget child) {
      final CurvedAnimation curved = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutCubic,
        reverseCurve: Curves.easeInCubic,
      );
      return FadeTransition(opacity: curved, child: child);
    },
  );
}

/// 弹窗标题栏，标题 + 关闭按钮。
class GlassDialogHeader extends StatelessWidget {
  const GlassDialogHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.trailing,
  });

  final String title;
  final String? subtitle;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: <Widget>[
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: <Widget>[
              Text(
                title,
                style: TextStyle(
                  color: AppColors.ink,
                  fontSize: 17,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.2,
                ),
              ),
              if (subtitle != null) ...<Widget>[
                const SizedBox(height: 4),
                Text(
                  subtitle!,
                  style: TextStyle(color: AppColors.inkFaint, fontSize: 12),
                ),
              ],
            ],
          ),
        ),
        ?trailing,
      ],
    );
  }
}

/// 让弹窗贴着触发点（图标）弹出，并自动避让屏幕边缘。
class _AnchorLayout extends SingleChildLayoutDelegate {
  const _AnchorLayout({
    required this.anchor,
    required this.maxWidth,
    required this.maxHeight,
  });

  final Offset anchor;
  final double maxWidth;
  final double maxHeight;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    return BoxConstraints(maxWidth: maxWidth, maxHeight: maxHeight);
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    double x = anchor.dx - childSize.width / 2;
    double y = anchor.dy + 18;
    if (y + childSize.height > size.height - 12) {
      y = anchor.dy - childSize.height - 18;
    }
    final double maxX = mathMax(12, size.width - childSize.width - 12);
    final double maxY = mathMax(12, size.height - childSize.height - 12);
    return Offset(
      x.clamp(12.0, maxX).toDouble(),
      y.clamp(12.0, maxY).toDouble(),
    );
  }

  @override
  bool shouldRelayout(_AnchorLayout oldDelegate) {
    return oldDelegate.anchor != anchor ||
        oldDelegate.maxWidth != maxWidth ||
        oldDelegate.maxHeight != maxHeight;
  }
}

double mathMax(double a, double b) => a > b ? a : b;
