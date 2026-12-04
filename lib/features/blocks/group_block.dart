import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/glass.dart';
import '../../data/models.dart';

/// 单个图标磁贴：圆角方块 + 渐变底 + 白色图标，下方一行名称。
class IconTile extends StatelessWidget {
  const IconTile({
    super.key,
    required this.item,
    required this.size,
    this.onTap,
    this.onLongPress,
    this.onSecondaryTap,
    this.labelLines = 1,
  });

  final DesktopItem item;
  final double size;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final void Function(Offset globalPosition)? onSecondaryTap;

  /// 名称最多显示几行（文件夹弹窗里用 2 行）。
  final int labelLines;

  @override
  Widget build(BuildContext context) {
    final double radius = size * 0.29;
    final bool isFolder = item.kind == ItemKind.folder;
    // favicon 有自己的底色，如果继续用域名强调色会在四周露出一圈彩色（常见是红色系），
    // 看起来像描边。这里统一用中性白底。
    final bool isFavicon =
        !isFolder &&
        item.iconMode == IconMode.favicon &&
        (item.iconUrl?.isNotEmpty ?? false);
    final Widget tile = Pressable(
      onTap: onTap,
      onLongPress: onLongPress,
      scale: 0.92,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          Container(
            width: size,
            height: size,
            clipBehavior: isFavicon ? Clip.antiAlias : Clip.none,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(radius),
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: isFolder
                    ? <Color>[
                        Colors.white.withValues(alpha: 0.26),
                        Colors.white.withValues(alpha: 0.12),
                        Colors.white.withValues(alpha: 0.05),
                      ]
                    : isFavicon
                    ? const <Color>[
                        Color(0xFFFDFEFF),
                        Color(0xFFF1F4FB),
                        Color(0xFFE6EBF6),
                      ]
                    : <Color>[
                        Color.lerp(item.tint, Colors.white, 0.22)!,
                        item.tint,
                        Color.lerp(item.tint, Colors.black, 0.28)!,
                      ],
              ),
              border: isFavicon
                  ? null
                  : Border.all(
                      color: Colors.white.withValues(
                        alpha: isFolder ? 0.30 : 0.22,
                      ),
                    ),
              boxShadow: <BoxShadow>[
                BoxShadow(
                  color: isFolder
                      ? AppColors.shadowSoft
                      : isFavicon
                      ? Colors.black.withValues(alpha: 0.18)
                      : item.tint.withValues(alpha: 0.30),
                  blurRadius: size * 0.28,
                  offset: Offset(0, size * 0.12),
                ),
              ],
            ),
            // favicon 铺满整个方块，外框用前景描边保持和计算器一致。
            foregroundDecoration: isFavicon
                ? BoxDecoration(
                    borderRadius: BorderRadius.circular(radius),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.22),
                    ),
                  )
                : null,
            child: isFolder
                ? _FolderGlyph(item: item, size: size)
                : _ItemGlyph(item: item, size: size),
          ),
          SizedBox(height: size * 0.13),
          SizedBox(
            width: size * 1.16,
            child: Text(
              item.name,
              maxLines: labelLines,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: AppColors.ink,
                fontSize: math.max(10, size * 0.15),
                fontWeight: AppColors.isLight
                    ? FontWeight.w600
                    : FontWeight.w500,
                letterSpacing: 0.1,
                // 浅色下深色文字再加深色阴影会发糊，直接去掉。
                shadows: AppColors.isLight
                    ? null
                    : const <Shadow>[
                        Shadow(color: Color(0x66000000), blurRadius: 6),
                      ],
              ),
            ),
          ),
        ],
      ),
    );
    if (onSecondaryTap == null) return tile;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onSecondaryTapDown: (TapDownDetails details) =>
          onSecondaryTap!(details.globalPosition),
      child: tile,
    );
  }
}

/// 单个图标的图形：网站 favicon / 纯色首字 / 内置图标。
class _ItemGlyph extends StatelessWidget {
  const _ItemGlyph({required this.item, required this.size});

  final DesktopItem item;
  final double size;

  Widget _letter() {
    return Center(
      child: Text(
        item.initial,
        style: TextStyle(
          color: Colors.white,
          fontSize: size * 0.42,
          fontWeight: FontWeight.w600,
          height: 1,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (item.iconMode == IconMode.favicon) {
      final String? iconUrl = item.iconUrl;
      // 只渲染后端保存的高清本地图标；远程/旧版低清图标一律先用品牌色首字，
      // 等迁移完成后再换成 icons2 的地址。
      if (iconUrl == null || !iconUrl.contains('/media/icons2/')) {
        return _letter();
      }
      return SizedBox.expand(
        child: ClipRRect(
          borderRadius: BorderRadius.circular(size * 0.29),
          child: Image.network(
            iconUrl,
            fit: BoxFit.cover,
            width: size,
            height: size,
            filterQuality: FilterQuality.high,
            errorBuilder: (_, _, _) => _letter(),
            loadingBuilder: (
              BuildContext context,
              Widget child,
              ImageChunkEvent? progress,
            ) => progress == null ? child : _letter(),
          ),
        ),
      );
    }
    if (item.iconMode == IconMode.letter) return _letter();
    return Center(
      child: Icon(item.icon, size: size * 0.46, color: Colors.white),
    );
  }
}

/// 文件夹图标：内部成员缩略图拼贴（最多 9 个）。
class _FolderGlyph extends StatelessWidget {
  const _FolderGlyph({required this.item, required this.size});

  final DesktopItem item;
  final double size;

  @override
  Widget build(BuildContext context) {
    final List<DesktopItem> children = item.children.take(9).toList();
    const int cross = 3;
    const int rows = 3;
    final double gap = size * 0.045;

    return Padding(
      padding: EdgeInsets.all(size * 0.11),
      child: LayoutBuilder(
        builder: (BuildContext context, BoxConstraints c) {
          final double cell = (c.maxWidth - gap * (cross - 1)) / cross;
          return Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: List<Widget>.generate(rows, (int row) {
              return Padding(
                padding: EdgeInsets.only(bottom: row == rows - 1 ? 0 : gap),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: List<Widget>.generate(cross, (int col) {
                    final int index = row * cross + col;
                    final DesktopItem? child = index < children.length
                        ? children[index]
                        : null;
                    return Padding(
                      padding: EdgeInsets.only(
                        right: col == cross - 1 ? 0 : gap,
                      ),
                      child: Container(
                        width: cell,
                        height: cell,
                        decoration: BoxDecoration(
                          color: child == null
                              ? Colors.white.withValues(alpha: 0.06)
                              : child.iconMode == IconMode.favicon &&
                                    (child.iconUrl?.isNotEmpty ?? false)
                              ? Colors.white.withValues(alpha: 0.90)
                              : Color.lerp(child.tint, Colors.white, 0.16),
                          borderRadius: BorderRadius.circular(cell * 0.3),
                        ),
                        child: child == null
                            ? null
                            : _ItemGlyph(item: child, size: cell),
                      ),
                    );
                  }),
                ),
              );
            }),
          );
        },
      ),
    );
  }
}

/// 桌面上的单个图标块：无容器、无分组标题，直接铺在网格里。
class IconBlockView extends StatelessWidget {
  const IconBlockView({
    super.key,
    required this.block,
    required this.tileSize,
    required this.onOpen,
    this.onMenu,
  });

  final IconBlock block;
  final double tileSize;
  final void Function(DesktopItem item) onOpen;
  final VoidCallback? onMenu;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: IconTile(
          item: block.item,
          size: tileSize,
          onTap: () => onOpen(block.item),
          onLongPress: onMenu,
        ),
      ),
    );
  }
}

/// 打开文件夹浮层。
///
/// 内部顺序即布局顺序；把图标拖出面板会立即隐藏面板，并把后续指针事件
/// 交给桌面同一套拖放状态机，松手时落在占位格。
Future<void> showFolderDialog(
  BuildContext context,
  DesktopItem folder,
  void Function(DesktopItem item) onOpen, {
  Offset? anchor,
  VoidCallback? onChanged,
  void Function(DesktopItem item, DesktopItem folder, Offset position)?
  onDetachOut,
  void Function(Offset position)? onExternalMove,
  VoidCallback? onExternalEnd,
  void Function(DesktopItem item, DesktopItem folder, Offset position)?
  onItemMenu,
  Listenable? refreshOn,
}) {
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: false,
    barrierLabel: 'folder',
    barrierColor: Colors.transparent,
    transitionDuration: const Duration(milliseconds: 180),
    pageBuilder: (BuildContext dialogContext, _, _) {
      return GlassScope(
        child: _FolderOverlay(
          folder: folder,
          anchor: anchor,
          onOpen: onOpen,
          onChanged: onChanged,
          onDetachOut: onDetachOut,
          onExternalMove: onExternalMove,
          onExternalEnd: onExternalEnd,
          onItemMenu: onItemMenu,
          refreshOn: refreshOn,
        ),
      );
    },
    transitionBuilder: (_, Animation<double> animation, _, Widget child) {
      return FadeTransition(opacity: animation, child: child);
    },
  );
}

class _FolderOverlay extends StatefulWidget {
  const _FolderOverlay({
    required this.folder,
    required this.onOpen,
    this.anchor,
    this.onChanged,
    this.onDetachOut,
    this.onExternalMove,
    this.onExternalEnd,
    this.onItemMenu,
    this.refreshOn,
  });

  final DesktopItem folder;
  final Offset? anchor;
  final void Function(DesktopItem item) onOpen;
  final VoidCallback? onChanged;
  final void Function(DesktopItem item, DesktopItem folder, Offset position)?
  onDetachOut;
  final void Function(Offset position)? onExternalMove;
  final VoidCallback? onExternalEnd;
  final void Function(DesktopItem item, DesktopItem folder, Offset position)?
  onItemMenu;
  final Listenable? refreshOn;

  @override
  State<_FolderOverlay> createState() => _FolderOverlayState();
}

class _FolderOverlayState extends State<_FolderOverlay> {
  static const double _tile = 72;
  static const double _rowHeight = 120;
  static const double _gap = 14;
  static const double _padding = 16;

  final GlobalKey _panelKey = GlobalKey();
  final GlobalKey _gridKey = GlobalKey();

  int? _dragIndex;
  Offset _downGlobal = Offset.zero;
  Offset _pointerGlobal = Offset.zero;
  bool _dragging = false;
  bool _detached = false;
  DateTime _dragEndedAt = DateTime.fromMillisecondsSinceEpoch(0);

  // 网格几何：每行几个、内容宽度、居中偏移。
  int _perRow = 4;
  double _originX = 0;

  List<DesktopItem> get _items => widget.folder.children;

  @override
  void initState() {
    super.initState();
    widget.refreshOn?.addListener(_onExternallyChanged);
  }

  @override
  void dispose() {
    widget.refreshOn?.removeListener(_onExternallyChanged);
    super.dispose();
  }

  void _onExternallyChanged() {
    if (mounted) setState(() {});
  }

  void _notify() => widget.onChanged?.call();

  void _layoutGrid(int columns, double contentWidth) {
    _perRow = columns;
    final double gridWidth = columns * _tile + (columns - 1) * _gap;
    // 面板按内容收缩后左右内边距一致；只有 1–2 个图标时居中。
    _originX = math.max(0, (contentWidth - gridWidth) / 2);
  }

  Offset _tileOrigin(int index) {
    final int col = index % _perRow;
    final int row = index ~/ _perRow;
    return Offset(_originX + col * (_tile + _gap), row * (_rowHeight + _gap));
  }

  int _indexAt(Offset global) {
    if (_items.isEmpty) return 0;
    final RenderBox? box =
        _gridKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) return _dragIndex ?? 0;
    final Offset local = box.globalToLocal(global);
    final int col = ((local.dx - _originX) / (_tile + _gap)).floor().clamp(
      0,
      _perRow - 1,
    );
    final int row = (local.dy / (_rowHeight + _gap)).floor().clamp(0, 999);
    return (row * _perRow + col).clamp(0, _items.length - 1);
  }

  Rect? _panelRect() {
    final RenderBox? panel =
        _panelKey.currentContext?.findRenderObject() as RenderBox?;
    if (panel == null) return null;
    return panel.localToGlobal(Offset.zero) & panel.size;
  }

  void _onTileDown(int index, PointerDownEvent e) {
    if ((e.buttons & kPrimaryMouseButton) == 0) return;
    _downGlobal = e.position;
    _pointerGlobal = e.position;
    _dragIndex = index;
  }

  void _onPanelMove(PointerMoveEvent e) {
    if (_detached) {
      widget.onExternalMove?.call(e.position);
      return;
    }
    final int? index = _dragIndex;
    if (index == null) return;
    _pointerGlobal = e.position;
    if (!_dragging) {
      if ((e.position - _downGlobal).distance < 6) return;
      setState(() => _dragging = true);
    }

    // 指针离开面板 → 浮层立即隐藏，交给桌面继续拖。
    final Rect? rect = _panelRect();
    if (rect != null && !rect.inflate(8).contains(e.position)) {
      final int safe = index.clamp(0, _items.length - 1);
      final DesktopItem item = _items.removeAt(safe);
      setState(() {
        _detached = true;
        _dragIndex = null;
        _dragging = false;
      });
      _notify();
      widget.onDetachOut?.call(item, widget.folder, e.position);
      return;
    }

    // 内部拖动：列表顺序就是布局顺序，实时换位。
    final int target = _indexAt(e.position);
    if (target != index) {
      setState(() {
        final DesktopItem item = _items.removeAt(index);
        _items.insert(target, item);
        _dragIndex = target;
      });
      _notify();
    } else {
      setState(() {});
    }
  }

  void _onPanelUp(PointerUpEvent e) {
    if (_detached) {
      widget.onExternalEnd?.call();
      Navigator.of(context).pop();
      return;
    }
    if (_dragging) _dragEndedAt = DateTime.now();
    setState(() {
      _dragIndex = null;
      _dragging = false;
    });
  }

  void _onPanelCancel(PointerCancelEvent e) {
    if (_detached) {
      widget.onExternalEnd?.call();
      Navigator.of(context).pop();
      return;
    }
    setState(() {
      _dragIndex = null;
      _dragging = false;
    });
  }

  void _open(DesktopItem item) {
    if (_dragging || _detached) return;
    if (DateTime.now().difference(_dragEndedAt) <
        const Duration(milliseconds: 250)) {
      return;
    }
    Navigator.of(context).pop();
    widget.onOpen(item);
  }

  @override
  Widget build(BuildContext context) {
    final List<DesktopItem> items = _items;
    final Offset anchor =
        widget.anchor ?? MediaQuery.sizeOf(context).center(Offset.zero);

    return LayoutBuilder(
      builder: (BuildContext context, BoxConstraints constraints) {
        final double maxPanelWidth = math.min(constraints.maxWidth - 24, 520);
        final int maxColumns =
            ((maxPanelWidth - _padding * 2 + _gap) / (_tile + _gap))
                .floor()
                .clamp(1, 5);
        // 列数按实际图标数收缩，避免右侧留一大块空白。
        final int columns = math.max(
          1,
          math.min(maxColumns, items.length),
        );
        final double gridWidth = columns * _tile + (columns - 1) * _gap;
        final double contentWidth = math.max(gridWidth, 168);
        final double panelWidth = math.min(
          constraints.maxWidth - 24,
          contentWidth + _padding * 2,
        );
        _layoutGrid(columns, panelWidth - _padding * 2);

        final int rows = math.max(1, (items.length / _perRow).ceil());
        final double gridHeight = rows * _rowHeight + (rows - 1) * _gap;

        Offset? floatPos;
        if (_dragging && _dragIndex != null && !_detached) {
          final Rect? rect = _panelRect();
          if (rect != null) {
            floatPos = Offset(
              _pointerGlobal.dx - rect.left - _tile / 2,
              _pointerGlobal.dy - rect.top - _tile * 0.75,
            );
          }
        }

        return Stack(
          children: <Widget>[
            if (!_detached)
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => Navigator.of(context).pop(),
                  child: ColoredBox(color: AppColors.scrim),
                ),
              ),
            Positioned.fill(
              child: CustomSingleChildLayout(
                delegate: _FolderAnchor(
                  anchor: anchor,
                  maxWidth: panelWidth,
                  maxHeight: constraints.maxHeight * 0.86,
                ),
                child: Opacity(
                  opacity: _detached ? 0 : 1,
                  child: Listener(
                    behavior: HitTestBehavior.translucent,
                    onPointerMove: _onPanelMove,
                    onPointerUp: _onPanelUp,
                    onPointerCancel: _onPanelCancel,
                    child: Stack(
                      clipBehavior: Clip.none,
                      children: <Widget>[
                        GlassPanel(
                          key: _panelKey,
                          radius: 30,
                          // 左/右内边距与顶部一致，标题的左侧留白和上侧留白相同。
                          padding: const EdgeInsets.fromLTRB(16, 16, 16, 20),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Padding(
                                // 标题跟网格里最左侧图标左对齐。
                                padding: EdgeInsets.only(left: _originX),
                                child: Row(
                                  children: <Widget>[
                                    Icon(
                                      Icons.folder_rounded,
                                      key: const ValueKey<String>(
                                        'folder-title-icon',
                                      ),
                                      size: 16,
                                      color: AppColors.inkSoft,
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        widget.folder.name,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: AppColors.ink,
                                          fontSize: 15,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                    GlassIconButton(
                                      icon: Icons.close_rounded,
                                      size: 30,
                                      iconSize: 14,
                                      onTap: () => Navigator.of(context).pop(),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 10),
                              ConstrainedBox(
                                constraints: BoxConstraints(
                                  maxHeight: math.max(
                                    140,
                                    constraints.maxHeight * 0.62,
                                  ),
                                ),
                                child: SingleChildScrollView(
                                  child: SizedBox(
                                    width: contentWidth,
                                    height: gridHeight,
                                    child: Stack(
                                      key: _gridKey,
                                      clipBehavior: Clip.none,
                                      children: <Widget>[
                                        for (int i = 0; i < items.length; i++)
                                          AnimatedPositioned(
                                            key: ValueKey<String>(items[i].id),
                                            duration: const Duration(
                                              milliseconds: 200,
                                            ),
                                            curve: Curves.easeOutCubic,
                                            left: _tileOrigin(i).dx,
                                            top: _tileOrigin(i).dy,
                                            width: _tile,
                                            height: _rowHeight,
                                            child: Listener(
                                              behavior:
                                                  HitTestBehavior.deferToChild,
                                              onPointerDown: (
                                                PointerDownEvent e,
                                              ) => _onTileDown(i, e),
                                              child: AnimatedOpacity(
                                                duration: const Duration(
                                                  milliseconds: 120,
                                                ),
                                                opacity:
                                                    _dragging && _dragIndex == i
                                                    ? 0.25
                                                    : 1,
                                                child: IconTile(
                                                  item: items[i],
                                                  size: _tile,
                                                  labelLines: 2,
                                                  onTap: () => _open(items[i]),
                                                  onLongPress:
                                                      widget.onItemMenu == null
                                                      ? null
                                                      : () => widget.onItemMenu!(
                                                          items[i],
                                                          widget.folder,
                                                          _pointerGlobal,
                                                        ),
                                                  onSecondaryTap:
                                                      widget.onItemMenu == null
                                                      ? null
                                                      : (Offset position) =>
                                                            widget.onItemMenu!(
                                                              items[i],
                                                              widget.folder,
                                                              position,
                                                            ),
                                                ),
                                              ),
                                            ),
                                          ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (floatPos != null && _dragIndex != null)
                          Positioned(
                            left: floatPos.dx,
                            top: floatPos.dy,
                            child: IgnorePointer(
                              child: Transform.scale(
                                scale: 1.08,
                                child: IconTile(
                                  item: items[_dragIndex!],
                                  size: _tile,
                                  labelLines: 2,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// 把文件夹面板放在图标下方并避让屏幕边缘。
class _FolderAnchor extends SingleChildLayoutDelegate {
  const _FolderAnchor({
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
    final double maxX = size.width - childSize.width - 12 > 12
        ? size.width - childSize.width - 12
        : 12;
    final double maxY = size.height - childSize.height - 12 > 12
        ? size.height - childSize.height - 12
        : 12;
    return Offset(
      x.clamp(12.0, maxX).toDouble(),
      y.clamp(12.0, maxY).toDouble(),
    );
  }

  @override
  bool shouldRelayout(_FolderAnchor oldDelegate) {
    return oldDelegate.anchor != anchor ||
        oldDelegate.maxWidth != maxWidth ||
        oldDelegate.maxHeight != maxHeight;
  }
}
